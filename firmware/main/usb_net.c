#include "usb_net.h"

#include "esp_check.h"
#include "esp_mac.h"
#include "esp_netif.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "lwip/def.h"
#include "tusb.h"
#include "usb.h"
#include "usb_descriptors.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define QUEUE_LENGTH 12

typedef struct {
    uint16_t length;
    uint8_t data[];
} packet_t;

static esp_netif_t *card;
static QueueHandle_t to_pc;
static packet_t *waiting;
static atomic_bool uplink, uplink_told;
uint8_t tud_network_mac_address[6];

const uint8_t *usb_net_card_address(void)
{
    return tud_network_mac_address;
}

static bool active(void)
{
    return usb_descriptors_mode() == USB_MODE_NET;
}

static void drop_all(void)
{
    free(waiting);
    waiting = NULL;
    packet_t *packet;
    while (xQueueReceive(to_pc, &packet, 0)) {
        free(packet);
    }
}

static esp_err_t transmit(void *handle, void *buffer, size_t length)
{
    if (!active() || length > CFG_TUD_NET_MTU) {
        return ESP_FAIL;
    }
    packet_t *packet = malloc(sizeof(packet_t) + length);
    if (packet == NULL) {
        return ESP_ERR_NO_MEM;
    }
    packet->length = (uint16_t)length;
    memcpy(packet->data, buffer, length);
    if (!xQueueSend(to_pc, &packet, 0)) {
        free(packet);
        return ESP_ERR_NO_MEM;
    }
    usb_wake();
    return ESP_OK;
}

static void free_received(void *handle, void *buffer)
{
    free(buffer);
}

bool tud_network_recv_cb(const uint8_t *data, uint16_t length)
{
    uint8_t *copy = card != NULL && length > 0 ? malloc(length) : NULL;
    if (copy != NULL) {
        memcpy(copy, data, length);
        esp_netif_receive(card, copy, length, NULL);
    }
    tud_network_recv_renew();
    return true;
}

uint16_t tud_network_xmit_cb(uint8_t *destination, void *reference, uint16_t argument)
{
    packet_t *packet = reference;
    memcpy(destination, packet->data, packet->length);
    return packet->length;
}

void tud_network_init_cb(void)
{
}

bool tud_network_default_link_state_cb(void)
{
    return uplink;
}

void usb_net_poll(void)
{
    if (to_pc == NULL) {
        return;
    }
    if (!active() || !tud_mounted()) {
        drop_all();
        uplink_told = false;
        return;
    }
    if (uplink != uplink_told) {
        uplink_told = (bool)uplink;
        tud_network_link_state(0, uplink);
    }
    while (waiting != NULL || xQueueReceive(to_pc, &waiting, 0)) {
        if (!tud_network_can_xmit(waiting->length)) {
            return;
        }
        tud_network_xmit(waiting, 0);
        free(waiting);
        waiting = NULL;
    }
}

void usb_net_uplink(bool is_up)
{
    uplink = is_up;
    usb_wake();
}

void usb_net_configure(const netconf_t *settings, uint32_t wifi_dns)
{
    esp_netif_dhcps_stop(card);
    esp_netif_ip_info_t address = {
        .ip = {.addr = htonl(settings->address)},
        .gw = {.addr = htonl(settings->address)},
        .netmask = {.addr = htonl(netconf_mask(settings->prefix))},
    };
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_netif_set_ip_info(card, &address));
    uint32_t dns = settings->dns != 0 ? settings->dns : wifi_dns;
    uint8_t offer = dns != 0;
    esp_netif_dhcps_option(card, ESP_NETIF_OP_SET, ESP_NETIF_DOMAIN_NAME_SERVER, &offer, sizeof(offer));
    if (dns != 0) {
        esp_netif_dns_info_t server = {.ip = {.type = ESP_IPADDR_TYPE_V4, .u_addr.ip4.addr = htonl(dns)}};
        esp_netif_set_dns_info(card, ESP_NETIF_DNS_MAIN, &server);
    }
    if (settings->dhcp) {
        ESP_ERROR_CHECK_WITHOUT_ABORT(esp_netif_dhcps_start(card));
    }
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_netif_napt_enable(card));
}

void usb_net_start(void)
{
    if (card != NULL) {
        return;
    }
    to_pc = xQueueCreate(QUEUE_LENGTH, sizeof(packet_t *));
    ESP_ERROR_CHECK(esp_read_mac(tud_network_mac_address, ESP_MAC_ETH));
    uint8_t own[6];
    memcpy(own, tud_network_mac_address, sizeof(own));
    own[0] |= 0x02;
    own[5] ^= 0x01;

    static esp_netif_ip_info_t address;
    address.ip.addr = htonl(NETCONF_DEFAULT.address);
    address.gw.addr = address.ip.addr;
    address.netmask.addr = htonl(netconf_mask(NETCONF_DEFAULT.prefix));
    const esp_netif_inherent_config_t base = {
        .flags = ESP_NETIF_DHCP_SERVER | ESP_NETIF_FLAG_AUTOUP,
        .ip_info = &address,
        .if_key = "USB",
        .if_desc = "usb",
        .route_prio = 10,
    };
    static int handle;
    const esp_netif_driver_ifconfig_t driver = {
        .handle = &handle, .transmit = transmit, .driver_free_rx_buffer = free_received};
    const esp_netif_config_t config = {.base = &base, .driver = &driver, .stack = ESP_NETIF_NETSTACK_DEFAULT_ETH};
    card = esp_netif_new(&config);
    ESP_ERROR_CHECK(esp_netif_set_mac(card, own));
    esp_netif_action_start(card, NULL, 0, NULL);
}
