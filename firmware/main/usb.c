#include "usb.h"

#include "bridge.h"
#include "card_setup.h"
#include "device/usbd_pvt.h"
#include "esp_private/usb_phy.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "setup_port.h"
#include "storage.h"
#include "tusb.h"
#include "usb_descriptors.h"
#include "usb_net.h"
#include <stdatomic.h>
#include <string.h>

#define TASK_PERIOD_MS 5
#define REPORT_TIMEOUT_MS 1000
#define BEFORE_RECONNECT_MS 200
#define DISCONNECTED_MS 500
#define CARD_GREETING "rdbg-card\n"
#define AGENT_AFTER_MS 300

typedef struct __attribute__((packed)) {
    uint8_t buttons;
    int16_t dx;
    int16_t dy;
    int8_t wheel;
} mouse_report_t;

typedef struct __attribute__((packed)) {
    uint8_t buttons;
    uint16_t x;
    uint16_t y;
    int8_t wheel;
} pointer_report_t;

static atomic_bool wake_pending;
static _Atomic uint8_t keyboard_leds;
static uint32_t sent_generation;
static atomic_bool mode_changed;
static atomic_bool net_wanted;

static bool endpoint_busy(void)
{
    return tud_mounted() && usbd_edpt_busy(0, ENDPOINT_CDC_IN);
}

static bool port_open(void)
{
    return tud_mounted() && usb_descriptors_mode() != USB_MODE_NET && (tud_cdc_get_line_state() & 1);
}

static void move_agent_to_app(void)
{
    static uint8_t buffer[512];
    size_t available, room;
    while ((available = tud_cdc_available()) > 0 && (room = bridge_agent_room()) > 0) {
        size_t length = TU_MIN(TU_MIN(available, room), sizeof(buffer));
        length = tud_cdc_read(buffer, length);
        bridge_agent_write(buffer, length);
    }
}

static void move_app_to_agent(void)
{
    static uint8_t buffer[CFG_TUD_CDC_TX_BUFSIZE];
    while (port_open()) {
        size_t space = tud_cdc_write_available();
        bool idle = space == CFG_TUD_CDC_TX_BUFSIZE && !endpoint_busy();
        uint32_t generation;
        size_t length = bridge_agent_read(buffer, space, idle, &generation);
        if (generation != sent_generation) {
            sent_generation = generation;
            tud_cdc_write_clear();
        }
        if (length == 0) {
            break;
        }
        tud_cdc_write(buffer, length);
    }
    tud_cdc_write_flush();
}

void tud_cdc_line_state_cb(uint8_t interface, bool dtr, bool rts)
{
    if (!dtr) {
        tud_cdc_write_clear();
        tud_cdc_read_flush();
    }
}

static void serve_port(void)
{
    static const char GREETING[] = CARD_GREETING;
    static struct {
        bool is_open, is_card, is_agent, is_known, is_greeted;
        size_t matched;
        TickType_t opened_at;
    } port;
    bool is_open = port_open();
    if (is_open != port.is_open) {
        if (port.is_card) {
            setup_port_set_open(false);
        }
        memset(&port, 0, sizeof(port));
        port.is_open = is_open;
        port.opened_at = xTaskGetTickCount();
    }
    uint8_t byte;
    while (is_open && !port.is_known && tud_cdc_peek(&byte)) {
        if (byte != (uint8_t)GREETING[port.matched]) {
            port.is_known = port.is_agent = true;
            bridge_set_dtr(true, endpoint_busy());
            bridge_agent_write((const uint8_t *)GREETING, port.matched);
        } else {
            tud_cdc_read(&byte, 1);
            port.is_known = port.is_greeted = ++port.matched == sizeof(GREETING) - 1;
        }
    }
    if (port.is_greeted && !port.is_card && card_setup_open()) {
        port.is_card = true;
        port.is_agent = false;
        setup_port_set_open(true);
    }
    if (port.is_greeted) {
        port.is_agent = false;
    } else if (is_open && port.matched == 0 && xTaskGetTickCount() - port.opened_at >= pdMS_TO_TICKS(AGENT_AFTER_MS)) {
        port.is_agent = true;
    }
    bridge_set_dtr(is_open && port.is_agent, endpoint_busy());
    if (port.is_card) {
        setup_port_move();
    } else if (port.is_agent && (port.is_known || port.matched == 0)) {
        move_agent_to_app();
        move_app_to_agent();
    }
}

static usb_mode_t wanted_mode(void)
{
    return storage_boot_mode() ? USB_MODE_BOOT : net_wanted ? USB_MODE_NET : USB_MODE_NORMAL;
}

void usb_apply_mode(void)
{
    if (wanted_mode() != usb_descriptors_mode()) {
        mode_changed = true;
    }
}

void usb_reconnect(void)
{
    mode_changed = true;
}

void usb_set_net(bool wanted)
{
    net_wanted = wanted;
    usb_apply_mode();
}

static void reconnect(void)
{
    static TickType_t noticed_at;
    static bool noticed;
    if (!noticed) {
        noticed = true;
        noticed_at = xTaskGetTickCount();
    }
    if (xTaskGetTickCount() - noticed_at < pdMS_TO_TICKS(BEFORE_RECONNECT_MS)) {
        return;
    }
    noticed = false;
    mode_changed = false;
    tud_disconnect();
    bridge_set_dtr(false, false);
    vTaskDelay(pdMS_TO_TICKS(DISCONNECTED_MS));
    storage_reconnected();
    usb_descriptors_set_mode(wanted_mode());
    tud_connect();
}

void usb_start_controller(void)
{
    const usb_phy_config_t phy = {
        .controller = USB_PHY_CTRL_OTG,
        .target = USB_PHY_TARGET_INT,
        .otg_mode = USB_OTG_MODE_DEVICE,
        .otg_speed = USB_PHY_SPEED_FULL,
    };
    usb_phy_handle_t phy_handle;
    ESP_ERROR_CHECK(usb_new_phy(&phy, &phy_handle));
    const tusb_rhport_init_t init = {.role = TUSB_ROLE_DEVICE, .speed = TUSB_SPEED_FULL};
    ESP_ERROR_CHECK(tusb_init(0, &init) ? ESP_OK : ESP_FAIL);
}

static void usb_task(void *argument)
{
    usb_start_controller();
    while (true) {
        tud_task_ext(TASK_PERIOD_MS, false);
        if (usb_descriptors_mode() != USB_MODE_NET) {
            serve_port();
        }
        usb_net_poll();
        if (mode_changed) {
            reconnect();
        }
    }
}

static void woken(void *argument)
{
    wake_pending = false;
}

void usb_wake(void)
{
    if (tud_inited() && !atomic_exchange(&wake_pending, true)) {
        usbd_defer_func(woken, NULL, false);
    }
}

static const char *wait_for_keyboard(void)
{
    for (int waited = 0; waited < REPORT_TIMEOUT_MS; waited++) {
        if (tud_suspended()) {
            tud_remote_wakeup();
        } else if (tud_hid_ready()) {
            return NULL;
        }
        vTaskDelay(pdMS_TO_TICKS(1));
    }
    return "the PC does not take keyboard and mouse input";
}

const char *usb_keyboard_report(uint8_t modifiers, const uint8_t usages[KEYS_PER_REPORT])
{
    const char *error = wait_for_keyboard();
    if (error != NULL) {
        return error;
    }
    hid_keyboard_report_t report = {.modifier = modifiers};
    memcpy(report.keycode, usages, KEYS_PER_REPORT);
    uint8_t id = tud_hid_get_protocol() == HID_PROTOCOL_BOOT ? 0 : REPORT_ID_KEYBOARD;
    return tud_hid_report(id, &report, sizeof(report)) ? NULL : "the key press could not be sent";
}

static const char *send_mouse_report(uint8_t id, const void *report, uint16_t length)
{
    const char *error = wait_for_keyboard();
    if (error != NULL) {
        return error;
    }
    if (tud_hid_get_protocol() == HID_PROTOCOL_BOOT) {
        return "the PC is in its boot menu, which only takes the keyboard";
    }
    return tud_hid_report(id, report, length) ? NULL : "the mouse input could not be sent";
}

const char *usb_mouse_report(const mouse_input_t *input)
{
    mouse_report_t report = {.buttons = input->buttons, .dx = input->dx, .dy = input->dy, .wheel = input->wheel};
    return send_mouse_report(REPORT_ID_MOUSE, &report, sizeof(report));
}

const char *usb_pointer_report(const pointer_input_t *input)
{
    pointer_report_t report = {.buttons = input->buttons, .x = input->x, .y = input->y, .wheel = input->wheel};
    return send_mouse_report(REPORT_ID_POINTER, &report, sizeof(report));
}

uint8_t usb_keyboard_leds(void)
{
    return keyboard_leds;
}

uint16_t tud_hid_get_report_cb(uint8_t instance, uint8_t id, hid_report_type_t type, uint8_t *buffer, uint16_t length)
{
    return 0;
}

void tud_hid_set_report_cb(uint8_t instance, uint8_t id, hid_report_type_t type, const uint8_t *buffer, uint16_t length)
{
    if (type == HID_REPORT_TYPE_OUTPUT && length > 0) {
        keyboard_leds = buffer[0];
    }
}

void tud_mount_cb(void)
{
    storage_host_configured();
}

void tud_umount_cb(void)
{
    keyboard_leds = 0;
}

void usb_start(void)
{
    usb_descriptors_init();
    usb_descriptors_set_mode(wanted_mode());
    static StaticTask_t tcb;
    static StackType_t stack[6144];
    xTaskCreateStaticPinnedToCore(usb_task, "usb", sizeof(stack), NULL, 7, stack, &tcb, 1);
}
