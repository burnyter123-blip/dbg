#include "net.h"

#include "bridge.h"
#include "esp_check.h"
#include "esp_event.h"
#include "esp_netif.h"
#include "esp_wifi.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "lwip/def.h"
#include "netconf.h"
#include "settings.h"
#include "storage.h"
#include "usb.h"
#include "usb_net.h"
#include "utf8.h"
#include <stdlib.h>
#include <string.h>

#define ADDRESS_SETTING "network"
#define SAVED_SETTING "wifi"
#define PASSWORD_SIZE 64
#define SCAN_RECORDS 32
#define ATTEMPTS 3
#define BY_HAND (-1)

typedef enum {
    NET_OFF,
    NET_IDLE,
    NET_JOINING,
    NET_ONLINE,
    NET_FAILED,
} net_state_t;

typedef struct {
    char ssid[NETWORK_NAME_SIZE];
    char password[PASSWORD_SIZE];
} credentials_t;

static const char *const STATE_NAMES[] = {"off", "idle", "joining", "online", "failed"};

static StaticSemaphore_t lock_storage;
static SemaphoreHandle_t lock;
static netconf_t settings;
static struct {
    int count;
    credentials_t networks[NETWORK_SAVED];
} saved;
static bool started_once;
static bool enabled;
static net_state_t state = NET_OFF;
static credentials_t current;
static const char *problem;
static uint32_t uplink_address;
static int saved_attempt = BY_HAND;
static int attempts_left;
static char problem_text[112];

static void take(void)
{
    xSemaphoreTakeRecursive(lock, portMAX_DELAY);
}

static void give(void)
{
    xSemaphoreGiveRecursive(lock);
}

static int find_saved(const char *ssid)
{
    for (int i = 0; i < saved.count; i++) {
        if (strcmp(saved.networks[i].ssid, ssid) == 0) {
            return i;
        }
    }
    return -1;
}

static void remove_saved(int index)
{
    memmove(&saved.networks[index], &saved.networks[index + 1], (size_t)(saved.count - index - 1) * sizeof(credentials_t));
    saved.count--;
    memset(&saved.networks[saved.count], 0, sizeof(credentials_t));
}

static void remember_current(void)
{
    int index = find_saved(current.ssid);
    if (index == 0 && strcmp(saved.networks[0].password, current.password) == 0) {
        return;
    }
    if (index >= 0) {
        remove_saved(index);
    } else if (saved.count == NETWORK_SAVED) {
        saved.count--;
    }
    memmove(&saved.networks[1], &saved.networks[0], (size_t)saved.count * sizeof(credentials_t));
    saved.networks[0] = current;
    saved.count++;
    settings_save(SAVED_SETTING, &saved, sizeof(saved));
}

static void set_state(net_state_t next, const char *why)
{
    state = next;
    problem = why;
    if (next != NET_ONLINE) {
        uplink_address = 0;
        usb_net_uplink(false);
    }
    bridge_network_changed();
}

static void connect_current(void)
{
    wifi_config_t config = {0};
    strlcpy((char *)config.sta.ssid, current.ssid, sizeof(config.sta.ssid));
    strlcpy((char *)config.sta.password, current.password, sizeof(config.sta.password));
    config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
    config.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
    config.sta.pmf_cfg.capable = true;
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_wifi_set_config(WIFI_IF_STA, &config));
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_wifi_connect());
}

static void join(const credentials_t *wanted, int attempt)
{
    current = *wanted;
    saved_attempt = attempt;
    attempts_left = ATTEMPTS;
    set_state(NET_JOINING, NULL);
    connect_current();
}

static void join_next_saved(int index)
{
    if (index < saved.count) {
        join(&saved.networks[index], index);
    } else {
        memset(&current, 0, sizeof(current));
        set_state(NET_IDLE, NULL);
    }
}

static bool wrong_password(uint8_t reason)
{
    return reason == WIFI_REASON_AUTH_FAIL || reason == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
           reason == WIFI_REASON_HANDSHAKE_TIMEOUT || reason == WIFI_REASON_MIC_FAILURE;
}

static const char *explain(uint8_t reason)
{
    if (wrong_password(reason) || reason == WIFI_REASON_AUTH_EXPIRE) {
        return "The password is wrong, or the Wi-Fi did not accept the dongle.";
    }
    switch (reason) {
    case WIFI_REASON_NO_AP_FOUND:
    case WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY:
    case WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD:
    case WIFI_REASON_NO_AP_FOUND_IN_RSSI_THRESHOLD:
        return "The Wi-Fi was not found. The dongle only sees 2.4 GHz networks.";
    default:
        snprintf(problem_text, sizeof(problem_text), "The Wi-Fi did not let the dongle in (reason %u).", reason);
        return problem_text;
    }
}

static void on_disconnected(uint8_t reason)
{
    if (!enabled || reason == WIFI_REASON_ASSOC_LEAVE) {
        return;
    }
    if (state == NET_ONLINE) {
        attempts_left = ATTEMPTS;
        saved_attempt = BY_HAND;
        set_state(NET_JOINING, NULL);
        connect_current();
        return;
    }
    if (state != NET_JOINING) {
        return;
    }
    if (--attempts_left > 0 && !wrong_password(reason)) {
        connect_current();
    } else if (saved_attempt != BY_HAND) {
        join_next_saved(saved_attempt + 1);
    } else {
        set_state(NET_FAILED, explain(reason));
    }
}

static void on_address(const ip_event_got_ip_t *event)
{
    uint32_t address = ntohl(event->ip_info.ip.addr);
    uint32_t mask = ntohl(event->ip_info.netmask.addr);
    if (netconf_overlaps(&settings, address, mask)) {
        esp_wifi_disconnect();
        set_state(NET_FAILED, "This Wi-Fi uses the same addresses as the PC side. Change the addresses for the PC.");
        return;
    }
    remember_current();
    esp_netif_dns_info_t dns = {0};
    esp_netif_get_dns_info(event->esp_netif, ESP_NETIF_DNS_MAIN, &dns);
    usb_net_configure(&settings, ntohl(dns.ip.u_addr.ip4.addr));
    esp_netif_set_default_netif(event->esp_netif);
    uplink_address = address;
    state = NET_ONLINE;
    problem = NULL;
    usb_net_uplink(true);
    bridge_network_changed();
}

static void on_event(void *argument, esp_event_base_t base, int32_t id, void *data)
{
    take();
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_START) {
        join_next_saved(0);
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        on_disconnected(((wifi_event_sta_disconnected_t *)data)->reason);
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        on_address(data);
    } else if (base == IP_EVENT && id == IP_EVENT_STA_LOST_IP && state == NET_ONLINE) {
        set_state(NET_JOINING, NULL);
    }
    give();
}

static const char *start_wifi(void)
{
    if (!started_once) {
        ESP_ERROR_CHECK(esp_netif_init());
        ESP_ERROR_CHECK(esp_event_loop_create_default());
        esp_netif_create_default_wifi_sta();
        usb_net_start();
        ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, on_event, NULL));
        ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, ESP_EVENT_ANY_ID, on_event, NULL));
        wifi_init_config_t init = WIFI_INIT_CONFIG_DEFAULT();
        init.nvs_enable = 0;
        if (esp_wifi_init(&init) != ESP_OK) {
            return "the dongle has too little memory left for Wi-Fi";
        }
        esp_wifi_set_storage(WIFI_STORAGE_RAM);
        esp_wifi_set_mode(WIFI_MODE_STA);
        started_once = true;
    }
    return esp_wifi_start() == ESP_OK ? NULL : "the Wi-Fi of the dongle did not start";
}

static const char *set_enabled(bool wanted)
{
    if (wanted == enabled) {
        return NULL;
    }
    if (wanted) {
        if (storage_boot_mode()) {
            return "end the rescue mode first";
        }
        const char *error = start_wifi();
        if (error != NULL) {
            return error;
        }
        usb_net_configure(&settings, 0);
        enabled = true;
        state = NET_IDLE;
        problem = NULL;
    } else {
        enabled = false;
        esp_wifi_stop();
        memset(&current, 0, sizeof(current));
        set_state(NET_OFF, NULL);
    }
    usb_set_net(enabled);
    bridge_network_changed();
    return NULL;
}

static const char *change_settings(const control_network_change_t *change)
{
    netconf_t next = settings;
    if (change->address != NULL && !netconf_parse(change->address, &next.address)) {
        return "the address must look like 10.87.162.1";
    }
    if (change->dns != NULL) {
        next.dns = 0;
        if (change->dns[0] != '\0' && !netconf_parse(change->dns, &next.dns)) {
            return "the DNS server must be an address like 1.1.1.1, or empty";
        }
    }
    if (change->has_prefix) {
        next.prefix = (uint8_t)change->prefix;
    }
    if (change->has_dhcp) {
        next.dhcp = change->dhcp;
    }
    const char *error = netconf_check(&next);
    if (error != NULL || memcmp(&next, &settings, sizeof(next)) == 0) {
        return error;
    }
    settings = next;
    settings_save(ADDRESS_SETTING, &settings, sizeof(settings));
    if (enabled) {
        esp_netif_dns_info_t dns = {0};
        esp_netif_get_dns_info(esp_netif_get_handle_from_ifkey("WIFI_STA_DEF"), ESP_NETIF_DNS_MAIN, &dns);
        usb_net_configure(&settings, state == NET_ONLINE ? ntohl(dns.ip.u_addr.ip4.addr) : 0);
        usb_net_uplink(false);
        usb_net_uplink(state == NET_ONLINE);
    }
    bridge_network_changed();
    return NULL;
}

const char *net_set(const control_network_change_t *change)
{
    take();
    const char *error = change_settings(change);
    if (error == NULL && change->has_enabled) {
        error = set_enabled(change->enabled);
    }
    give();
    return error;
}

void net_get(control_network_t *network)
{
    take();
    memset(network, 0, sizeof(*network));
    network->enabled = enabled;
    network->state = STATE_NAMES[state];
    strlcpy(network->ssid, current.ssid, sizeof(network->ssid));
    network->problem = problem;
    wifi_ap_record_t access_point;
    if (state == NET_ONLINE && esp_wifi_sta_get_ap_info(&access_point) == ESP_OK) {
        network->has_signal = true;
        network->signal = access_point.rssi;
    }
    if (uplink_address != 0) {
        netconf_format(uplink_address, network->uplink);
    }
    netconf_format(settings.address, network->address);
    network->prefix = settings.prefix;
    network->dhcp = settings.dhcp;
    if (settings.dns != 0) {
        netconf_format(settings.dns, network->dns);
    }
    network->saved_count = saved.count;
    for (int i = 0; i < saved.count; i++) {
        strlcpy(network->saved[i], saved.networks[i].ssid, sizeof(network->saved[i]));
    }
    give();
}

static bool readable(const char *ssid)
{
    if (ssid[0] == '\0') {
        return false;
    }
    uint32_t character;
    while (*ssid != '\0') {
        if (!utf8_next(&ssid, &character) || character < 0x20) {
            return false;
        }
    }
    return true;
}

const char *net_scan(control_wifi_t *found, int capacity, int *count)
{
    take();
    bool possible = enabled && state != NET_JOINING;
    const char *error = !enabled ? "turn the network for the PC on first"
                                 : "the dongle is joining a Wi-Fi right now; try again in a moment";
    give();
    if (!possible) {
        return error;
    }
    if (esp_wifi_scan_start(NULL, true) != ESP_OK) {
        return "the dongle could not look for Wi-Fi networks";
    }
    uint16_t number = SCAN_RECORDS;
    wifi_ap_record_t *records = calloc(number, sizeof(*records));
    if (records == NULL || esp_wifi_scan_get_ap_records(&number, records) != ESP_OK) {
        free(records);
        esp_wifi_clear_ap_list();
        return "the dongle has too little memory left for the list";
    }
    take();
    *count = 0;
    for (int i = 0; i < number && *count < capacity; i++) {
        const char *ssid = (const char *)records[i].ssid;
        bool listed = !readable(ssid);
        for (int j = 0; j < *count && !listed; j++) {
            listed = strcmp(found[j].ssid, ssid) == 0;
        }
        if (listed) {
            continue;
        }
        control_wifi_t *entry = &found[(*count)++];
        strlcpy(entry->ssid, ssid, sizeof(entry->ssid));
        entry->signal = records[i].rssi;
        entry->secured = records[i].authmode != WIFI_AUTH_OPEN;
        entry->saved = find_saved(ssid) >= 0;
    }
    give();
    free(records);
    return NULL;
}

const char *net_join(const char *ssid, const char *password)
{
    take();
    const char *error = NULL;
    credentials_t wanted = {0};
    strlcpy(wanted.ssid, ssid, sizeof(wanted.ssid));
    int index = find_saved(ssid);
    if (password != NULL) {
        strlcpy(wanted.password, password, sizeof(wanted.password));
    } else if (index >= 0) {
        wanted = saved.networks[index];
    }
    if (!enabled) {
        error = "turn the network for the PC on first";
    } else {
        esp_wifi_disconnect();
        join(&wanted, BY_HAND);
    }
    give();
    return error;
}

static void leave(void)
{
    if (enabled && state != NET_IDLE) {
        esp_wifi_disconnect();
        memset(&current, 0, sizeof(current));
        set_state(NET_IDLE, NULL);
    } else {
        bridge_network_changed();
    }
}

const char *net_forget(const char *ssid)
{
    take();
    int index = find_saved(ssid);
    if (index >= 0) {
        remove_saved(index);
        settings_save(SAVED_SETTING, &saved, sizeof(saved));
    }
    if (strcmp(current.ssid, ssid) == 0) {
        leave();
    } else {
        bridge_network_changed();
    }
    give();
    return NULL;
}

void net_forget_all(void)
{
    take();
    memset(&saved, 0, sizeof(saved));
    settings_save(SAVED_SETTING, &saved, sizeof(saved));
    leave();
    give();
}

bool net_enabled(void)
{
    return enabled;
}

void net_init(void)
{
    lock = xSemaphoreCreateRecursiveMutexStatic(&lock_storage);
    settings = NETCONF_DEFAULT;
    settings_load(ADDRESS_SETTING, &settings, sizeof(settings));
    settings_load(SAVED_SETTING, &saved, sizeof(saved));
}
