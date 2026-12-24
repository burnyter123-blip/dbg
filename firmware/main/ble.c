#include "ble.h"

#include "button.h"
#include "driver/gpio.h"
#include "esp_check.h"
#include "esp_idf_version.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_timer.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "link.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include <stdatomic.h>
#include <stdio.h>

/*
 * NimBLE has no call for answering a write later, but its source allows it:
 * ble_att_svr_write() keeps the low byte of the access callback's result as the
 * ATT error, and ble_att_svr_tx_rsp() sends nothing at all if the write failed
 * with ATT error 0. So a result of 0x100 suppresses the answer, and
 * ble_answer_write() sends it once there is room. Without this the host task
 * would have to block, which also stops notifications, and with the agent
 * waiting for those the two directions would lock each other.
 */
#if ESP_IDF_VERSION_MAJOR != 5 || ESP_IDF_VERSION_MINOR != 5
#error "Check ble_att_svr_write() and ble_att_svr_tx_rsp() before using another ESP-IDF"
#endif
#define ANSWER_LATER 0x100
#define ATT_WRITE_RESPONSE 0x13
#define ATT_CHANNEL 4
int ble_att_tx(uint16_t connection, uint16_t channel, struct os_mbuf *packet);
struct os_mbuf *ble_hs_mbuf_l2cap_pkt(void);

void ble_store_config_init(void);

#define PREFERRED_MTU 517
#define NOTIFICATION_OVERHEAD 3
/* Fills two radio packets of 251 bytes, with 7 bytes of headers. */
#define BEST_PAYLOAD 495
#define SECURING_TIMEOUT_MS 30000
#define PIN_BUTTON 0
#define BUTTON_POLL_MS 50
#define PAIRING_WINDOW_MS 60000
#define FORGOTTEN_VISIBLE_MS 5000
/* Buffers left for the stack itself while notifications queue up. */
#define RESERVED_BUFFERS 12

#define UUID(number)                                                                                              \
    BLE_UUID128_INIT(0x10, 0xa3, 0xd5, 0xe0, 0xb7, 0x64, 0x21, 0x9f, 0x8a, 0x4b, 0x3e, 0x5c, number, 0x00, 0x1a, 0x7d)

static const char *TAG = "ble";

static const ble_uuid128_t service_uuid = UUID(0x01);
static const ble_uuid128_t control_uuid = UUID(0x02);
static const ble_uuid128_t data_in_uuid = UUID(0x03);
static const ble_uuid128_t data_out_uuid = UUID(0x04);

static uint16_t control_handle_value;
static uint16_t data_in_handle_value;
static uint16_t data_out_handle_value;

static char device_name[10];
static uint8_t own_address_type;
static struct ble_npl_callout securing_timeout;
static struct ble_npl_callout button_poll;
static ble_npl_time_t button_pressed_at;
static ble_npl_time_t button_window;
static ble_store_write_fn *write_store;

static _Atomic uint16_t current_connection = BLE_HS_CONN_HANDLE_NONE;
static _Atomic ble_state_t state = BLE_ADVERTISING;
static _Atomic bool pairing_open;
static _Atomic uint8_t forget_countdown;
static _Atomic bool forgotten;

static void advertise(void);

const char *ble_device_name(void)
{
    return device_name;
}

ble_state_t ble_state(void)
{
    return state;
}

bool ble_pairing_open(void)
{
    return pairing_open;
}

uint8_t ble_forget_countdown(void)
{
    return forget_countdown;
}

bool ble_forgotten(void)
{
    return forgotten;
}

/* A device that the operator has paired, over an encrypted link. */
static bool is_paired(uint16_t connection)
{
    struct ble_gap_conn_desc description;
    return ble_gap_conn_find(connection, &description) == 0 && description.sec_state.encrypted &&
           description.sec_state.bonded && description.sec_state.key_size == 16;
}

static bool knows_devices(void)
{
    int paired = 0;
    return ble_store_util_count(BLE_STORE_OBJ_TYPE_PEER_SEC, &paired) != 0 || paired > 0;
}

/*
 * Pairing needs no code, so the dongle decides when it is possible: as long as
 * it knows no device, and for a while after its button was pressed. At any other
 * time security level 1 makes the stack refuse to pair; devices that are paired
 * already are not affected. Runs in the host task, as the stack does.
 */
static void update_pairing(void)
{
    pairing_open = !knows_devices() || (button_window && ble_npl_time_get() - button_pressed_at < button_window);
    ble_hs_cfg.sm_sec_lvl = pairing_open ? 0 : 1;
}

/* For a lost phone: ends its connection and deletes the keys of all devices.
 * Runs in the host task. */
static bool forget_devices(void)
{
    /* The stack does not remove a device while it advertises. */
    ble_gap_adv_stop();
    ble_addr_t devices[MYNEWT_VAL(BLE_STORE_MAX_BONDS)];
    int count = 0;
    int error = ble_store_util_bonded_peers(devices, &count, MYNEWT_VAL(BLE_STORE_MAX_BONDS));
    for (int i = 0; i < count && error == 0; i++) {
        error = ble_gap_unpair(&devices[i]);
    }
    if (error != 0) {
        ESP_LOGE(TAG, "forgetting the paired devices failed: %d", error);
    }
    if (current_connection == BLE_HS_CONN_HANDLE_NONE) {
        advertise();
    } else {
        /* Advertising starts again when the connection has ended. */
        ble_disconnect("all devices are forgotten");
    }
    return !knows_devices();
}

static void on_button_poll(struct ble_npl_event *event)
{
    static button_t button;
    static uint32_t forgotten_at;
    uint32_t now = (uint32_t)(esp_timer_get_time() / 1000);
    switch (button_update(&button, gpio_get_level(PIN_BUTTON) == 0, now)) {
    case BUTTON_PRESSED:
        button_pressed_at = ble_npl_time_get();
        button_window = ble_npl_time_ms_to_ticks32(PAIRING_WINDOW_MS);
        break;
    case BUTTON_HELD:
        forgotten = forget_devices();
        forgotten_at = now;
        break;
    case BUTTON_NOTHING:
        break;
    }
    if (now - forgotten_at >= FORGOTTEN_VISIBLE_MS) {
        forgotten = false;
    }
    forget_countdown = button_countdown(&button, now);
    update_pairing();
    ble_npl_callout_reset(&button_poll, ble_npl_time_ms_to_ticks32(BUTTON_POLL_MS));
}

static int on_write(uint16_t connection, uint16_t attribute, struct ble_gatt_access_ctxt *context, void *argument)
{
    if (context->op != BLE_GATT_ACCESS_OP_WRITE_CHR) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    /* The characteristic flags already demand this. It is what decides who may
     * type on the PC, so it does not rest on the flags alone. */
    if (!is_paired(connection)) {
        return BLE_ATT_ERR_INSUFFICIENT_AUTHEN;
    }
    static uint8_t value[LINK_MAX_WRITE];
    uint16_t length;
    if (ble_hs_mbuf_to_flat(context->om, value, sizeof(value), &length) != 0) {
        return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    bridge_channel_t channel = attribute == data_in_handle_value ? BRIDGE_DATA : BRIDGE_CONTROL;
    switch (bridge_app_write(channel, value, length)) {
    case BRIDGE_ACCEPTED: return 0;
    case BRIDGE_ACCEPTED_ANSWER_LATER: return ANSWER_LATER;
    case BRIDGE_NO_ROOM: break;
    }
    if (channel == BRIDGE_DATA) {
        /* Such a write has no answer, and a lost byte breaks the session. */
        ble_disconnect("the app wrote more than it may");
    }
    return BLE_ATT_ERR_INSUFFICIENT_RES;
}

#define CONTROL_FLAGS (BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC)
#define DATA_IN_FLAGS (BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC)
#define NOTIFY_FLAGS (BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_NOTIFY_INDICATE_ENC)

static const struct ble_gatt_svc_def SERVICES[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &service_uuid.u,
        .characteristics =
            (struct ble_gatt_chr_def[]){
                {
                    .uuid = &control_uuid.u,
                    .access_cb = on_write,
                    .val_handle = &control_handle_value,
                    .flags = CONTROL_FLAGS | NOTIFY_FLAGS,
                },
                {
                    .uuid = &data_in_uuid.u,
                    .access_cb = on_write,
                    .val_handle = &data_in_handle_value,
                    .flags = DATA_IN_FLAGS,
                },
                {
                    .uuid = &data_out_uuid.u,
                    .access_cb = on_write,
                    .val_handle = &data_out_handle_value,
                    .flags = NOTIFY_FLAGS,
                },
                {0},
            },
    },
    {0},
};

size_t ble_max_payload(void)
{
    uint16_t connection = current_connection;
    /* The uplink task already asks before the stack is initialized. */
    uint16_t mtu = connection != BLE_HS_CONN_HANDLE_NONE ? ble_att_mtu(connection) : 0;
    if (mtu < BLE_ATT_MTU_DFLT) {
        mtu = BLE_ATT_MTU_DFLT;
    }
    size_t payload = mtu - NOTIFICATION_OVERHEAD;
    return payload < BEST_PAYLOAD ? payload : BEST_PAYLOAD;
}

bool ble_notify(bridge_channel_t channel, const uint8_t *data, size_t length)
{
    if (os_msys_num_free() < RESERVED_BUFFERS) {
        return false;
    }
    struct os_mbuf *packet = ble_hs_mbuf_from_flat(data, length);
    if (packet == NULL) {
        return false;
    }
    uint16_t attribute = channel == BRIDGE_DATA ? data_out_handle_value : control_handle_value;
    return ble_gatts_notify_custom(current_connection, attribute, packet) == 0;
}

bool ble_answer_write(void)
{
    struct os_mbuf *packet = ble_hs_mbuf_l2cap_pkt();
    if (packet == NULL) {
        return false;
    }
    const uint8_t opcode = ATT_WRITE_RESPONSE;
    if (os_mbuf_append(packet, &opcode, sizeof(opcode)) != 0) {
        os_mbuf_free_chain(packet);
        return false;
    }
    return ble_att_tx(current_connection, ATT_CHANNEL, packet) == 0;
}

void ble_disconnect(const char *reason)
{
    ESP_LOGW(TAG, "disconnecting: %s", reason);
    ble_gap_terminate(current_connection, BLE_ERR_REM_USER_CONN_TERM);
}

static void on_securing_timeout(struct ble_npl_event *event)
{
    if (state == BLE_SECURING) {
        ble_disconnect("not paired in time");
    }
}

static void on_connected(uint16_t connection)
{
    current_connection = connection;
    state = BLE_SECURING;
    ble_npl_callout_reset(&securing_timeout, ble_npl_time_ms_to_ticks32(SECURING_TIMEOUT_MS));
    ble_gap_security_initiate(connection);
}

static void on_encryption_changed(uint16_t connection, int status)
{
    if (status != 0 || !is_paired(connection)) {
        ble_disconnect("not paired");
        return;
    }
    ble_npl_callout_stop(&securing_timeout);
    state = BLE_CONNECTED;
    button_window = 0;
    update_pairing();
    ble_gap_set_prefered_le_phy(connection, BLE_GAP_LE_PHY_2M_MASK, BLE_GAP_LE_PHY_2M_MASK, 0);
    ble_gap_set_data_len(connection, 251, 2120);
    /* The shortest there is: some adapters send only a few small packets per
     * interval. Systems with a higher minimum use that. Given a range, BlueZ
     * takes the longest. */
    const struct ble_gap_upd_params fast = {
        .itvl_min = BLE_HCI_CONN_ITVL_MIN,
        .itvl_max = BLE_HCI_CONN_ITVL_MIN,
        .supervision_timeout = BLE_GAP_SUPERVISION_TIMEOUT_MS(4000),
    };
    ble_gap_update_params(connection, &fast);
}

static void on_disconnected(void)
{
    ble_npl_callout_stop(&securing_timeout);
    current_connection = BLE_HS_CONN_HANDLE_NONE;
    state = BLE_ADVERTISING;
    bridge_app_disconnected();
    advertise();
}

static void on_subscribed(uint16_t connection, uint16_t attribute, bool subscribed)
{
    if (attribute != data_out_handle_value && attribute != control_handle_value) {
        return;
    }
    if (subscribed && !is_paired(connection)) {
        ble_disconnect("subscribed without being paired");
        return;
    }
    bridge_app_subscribed(attribute == data_out_handle_value ? BRIDGE_DATA : BRIDGE_CONTROL, subscribed);
}

static int on_gap_event(struct ble_gap_event *event, void *argument)
{
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status == 0) {
            on_connected(event->connect.conn_handle);
        } else {
            advertise();
        }
        return 0;
    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "disconnected, reason 0x%x", event->disconnect.reason);
        on_disconnected();
        return 0;
    case BLE_GAP_EVENT_ENC_CHANGE:
        on_encryption_changed(event->enc_change.conn_handle, event->enc_change.status);
        return 0;
    case BLE_GAP_EVENT_SUBSCRIBE:
        on_subscribed(event->subscribe.conn_handle, event->subscribe.attr_handle, event->subscribe.cur_notify);
        return 0;
    case BLE_GAP_EVENT_REPEAT_PAIRING: {
        /* The app lost its keys and pairs again. */
        struct ble_gap_conn_desc description;
        if (!pairing_open || ble_gap_conn_find(event->repeat_pairing.conn_handle, &description) != 0) {
            return BLE_GAP_REPEAT_PAIRING_IGNORE;
        }
        ble_store_util_delete_peer(&description.peer_id_addr);
        return BLE_GAP_REPEAT_PAIRING_RETRY;
    }
    default:
        return 0;
    }
}

static void advertise(void)
{
    const struct ble_hs_adv_fields advertisement = {
        .flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP,
        .uuids128 = &service_uuid,
        .num_uuids128 = 1,
        .uuids128_is_complete = 1,
    };
    /* The name does not fit next to the UUID. */
    const struct ble_hs_adv_fields scan_response = {
        .name = (const uint8_t *)device_name,
        .name_len = strlen(device_name),
        .name_is_complete = 1,
    };
    const struct ble_gap_adv_params parameters = {
        .conn_mode = BLE_GAP_CONN_MODE_UND,
        .disc_mode = BLE_GAP_DISC_MODE_GEN,
    };
    ESP_ERROR_CHECK(ble_gap_adv_set_fields(&advertisement));
    ESP_ERROR_CHECK(ble_gap_adv_rsp_set_fields(&scan_response));
    int error = ble_gap_adv_start(own_address_type, NULL, BLE_HS_FOREVER, &parameters, on_gap_event, NULL);
    if (error != 0) {
        ESP_LOGE(TAG, "advertising failed: %d", error);
    }
}

static void on_sync(void)
{
    ESP_ERROR_CHECK(ble_hs_util_ensure_addr(0));
    ESP_ERROR_CHECK(ble_hs_id_infer_auto(0, &own_address_type));
    on_button_poll(NULL);
    advertise();
}

/* Subscriptions are not remembered for the next connection: subscribing starts
 * a session, so it has to happen when the app is ready for one. */
static int store_without_subscriptions(int type, const union ble_store_value *value)
{
    return type == BLE_STORE_OBJ_TYPE_CCCD ? 0 : write_store(type, value);
}

static void host_task(void *argument)
{
    nimble_port_run();
    nimble_port_freertos_deinit();
}

void ble_start(void)
{
    uint8_t mac[6];
    ESP_ERROR_CHECK(esp_read_mac(mac, ESP_MAC_BT));
    snprintf(device_name, sizeof(device_name), "rdbg-%02X%02X", mac[4], mac[5]);

    const gpio_config_t button = {
        .pin_bit_mask = 1ULL << PIN_BUTTON,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
    };
    ESP_ERROR_CHECK(gpio_config(&button));

    ESP_ERROR_CHECK(nimble_port_init());
    ble_npl_callout_init(&button_poll, nimble_port_get_dflt_eventq(), on_button_poll, NULL);
    ble_npl_callout_init(&securing_timeout, nimble_port_get_dflt_eventq(), on_securing_timeout, NULL);

    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_mitm = 0;
    ble_hs_cfg.sm_sc = 1;
    /* That mode also demands a code. Legacy pairing is not compiled in. */
    ble_hs_cfg.sm_sc_only = 0;
    ble_hs_cfg.sm_our_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_store_config_init();
    ble_hs_cfg.store_status_cb = ble_store_util_status_rr;
    write_store = ble_hs_cfg.store_write_cb;
    ble_hs_cfg.store_write_cb = store_without_subscriptions;

    ble_svc_gap_init();
    ble_svc_gatt_init();
    ESP_ERROR_CHECK(ble_gatts_count_cfg(SERVICES));
    ESP_ERROR_CHECK(ble_gatts_add_svcs(SERVICES));
    ESP_ERROR_CHECK(ble_svc_gap_device_name_set(device_name));
    ESP_ERROR_CHECK(ble_att_set_preferred_mtu(PREFERRED_MTU));
    nimble_port_freertos_init(host_task);
}
