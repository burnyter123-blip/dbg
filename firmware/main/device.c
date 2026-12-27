#include "device.h"

#include "bootstrap.h"
#include "bridge.h"
#include "clock.h"
#include "esp_app_desc.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "net.h"
#include "nvs.h"
#include "storage.h"
#include "usb.h"
#include "utf8.h"
#include <stdatomic.h>
#include <string.h>

#define KEY_HOLD_MS 10
#define CHORD_HOLD_MS 30
#define ACTIVITY_VISIBLE_MS 1000
#define WAIT_STEP_MS 20
#define LED_CAPS_LOCK 0x02
#define NVS_NAMESPACE "device"
#define NVS_LAYOUT "layout"
#define USUAL_LAYOUT "de"

static const char *const TAG = "device";
static const char *const APP_GONE = "the app disconnected";

static const board_t *board;
static _Atomic os_mode_t current_os = OS_WINDOWS;
static _Atomic(const char *) current_layout = USUAL_LAYOUT;
static _Atomic input_activity_t activity;
static _Atomic bool activity_running;
static _Atomic uint32_t activity_ended_at;
static pointing_t pointing = {.send_mouse = usb_mouse_report, .send_pointer = usb_pointer_report};

static void begin_activity(input_activity_t kind)
{
    activity = kind;
    activity_running = true;
}

static void end_activity(void)
{
    activity_ended_at = now_ms();
    activity_running = false;
}

input_activity_t device_input_activity(void)
{
    bool visible = activity_running || pointing_holds_buttons(&pointing) || now_ms() - activity_ended_at < ACTIVITY_VISIBLE_MS;
    return visible ? activity : INPUT_NONE;
}

os_mode_t device_os(void)
{
    return current_os;
}

const char *device_layout(void)
{
    return current_layout;
}

const char *device_firmware_version(void)
{
    return esp_app_get_description()->version;
}

static void queue_mode_changed(void)
{
    char json[96];
    json_writer_t writer = {.data = json, .capacity = sizeof(json)};
    json_write(&writer, "{\"event\":\"mode_changed\",\"os\":\"%s\",\"layout\":\"%s\"}", os_name(current_os),
               current_layout);
    bridge_queue_event(json);
}

static void set_mode(os_mode_t os)
{
    if (os != current_os) {
        current_os = os;
        queue_mode_changed();
    }
}

static void remember_layout(const char *name)
{
    nvs_handle_t nvs;
    ESP_ERROR_CHECK(nvs_open(NVS_NAMESPACE, NVS_READWRITE, &nvs));
    esp_err_t error = nvs_set_str(nvs, NVS_LAYOUT, name);
    if (error == ESP_OK) {
        error = nvs_commit(nvs);
    }
    if (error != ESP_OK) {
        ESP_LOGE(TAG, "the keyboard layout was not saved: %s", esp_err_to_name(error));
    }
    nvs_close(nvs);
}

void device_recall_layout(void)
{
    char name[LAYOUT_NAME_SIZE] = USUAL_LAYOUT;
    size_t size = sizeof(name);
    nvs_handle_t nvs;
    const char *error;
    if (nvs_open(NVS_NAMESPACE, NVS_READONLY, &nvs) == ESP_OK) {
        if (nvs_get_str(nvs, NVS_LAYOUT, name, &size) != ESP_OK) {
            strlcpy(name, USUAL_LAYOUT, sizeof(name));
        }
        nvs_close(nvs);
    }
    const char *layout = layout_find(name, &error);
    if (layout != NULL) {
        current_layout = layout;
    }
}

static const char *set_layout(const char *name)
{
    const char *error;
    const char *layout = layout_find(name, &error);
    if (layout == NULL) {
        return error;
    }
    if (strcmp(layout, current_layout) != 0) {
        current_layout = layout;
        remember_layout(layout);
        queue_mode_changed();
    }
    return NULL;
}

static pc_keyboard_t pc_keyboard(void)
{
    return (pc_keyboard_t){.layout = current_layout, .os = current_os};
}

static uint8_t letter_usage(char letter)
{
    pc_keyboard_t pc = pc_keyboard();
    return layout_letter_usage(letter, &pc);
}

static void get_status(control_status_t *status)
{
    *status = (control_status_t){
        .os = current_os,
        .layout = current_layout,
        .agent_connected = bridge_agent_connected(),
        .sd_present = storage_present(),
        .msc_image = storage_image(),
        .msc_is_disc = storage_is_disc(),
        .firmware = device_firmware_version(),
        .board = board->name,
        .board_problem = board->problem,
    };
    status->layouts = layout_names(&status->layout_count);
}

static const char *release_keys(void)
{
    return usb_keyboard_report(0, (const uint8_t[KEYS_PER_REPORT]){0});
}

static const char *press(uint8_t modifiers, const uint8_t usages[KEYS_PER_REPORT], uint32_t hold_ms)
{
    if (!bridge_request_alive()) {
        return APP_GONE;
    }
    const char *error = usb_keyboard_report(modifiers, usages);
    vTaskDelay(pdMS_TO_TICKS(hold_ms));
    const char *release_error = release_keys();
    vTaskDelay(pdMS_TO_TICKS(KEY_HOLD_MS));
    return error != NULL ? error : release_error;
}

static const char *press_stroke(keystroke_t stroke)
{
    return press(stroke.modifiers, (const uint8_t[KEYS_PER_REPORT]){stroke.usage}, KEY_HOLD_MS);
}

static const char *wait_while_alive(uint32_t milliseconds)
{
    uint32_t start = now_ms();
    while (now_ms() - start < milliseconds) {
        if (!bridge_request_alive()) {
            return APP_GONE;
        }
        vTaskDelay(pdMS_TO_TICKS(WAIT_STEP_MS));
    }
    return NULL;
}

static const char *check_caps_lock(void)
{
    return usb_keyboard_leds() & LED_CAPS_LOCK ? "Caps Lock is on at the PC; send the key capslock first" : NULL;
}

static const char *fire_payload(json_t *json, int steps)
{
    static const bootstrap_keyboard_t keyboard = {.press = press_stroke, .wait = wait_while_alive, .letter_usage = letter_usage};
    const char *error = check_caps_lock();
    if (error != NULL) {
        return error;
    }
    begin_activity(INPUT_TYPING);
    pc_keyboard_t pc = pc_keyboard();
    error = bootstrap_fire(json, steps, &pc, &keyboard);
    end_activity();
    return error;
}

static const char *each_character(const char *text, bool type)
{
    pc_keyboard_t pc = pc_keyboard();
    while (*text != '\0') {
        uint32_t character;
        if (!utf8_next(&text, &character)) {
            return "text is not valid UTF-8";
        }
        keystroke_t strokes[LAYOUT_MAX_STROKES];
        size_t count;
        const char *error = layout_character(character, &pc, strokes, &count);
        for (size_t i = 0; type && error == NULL && i < count; i++) {
            error = press_stroke(strokes[i]);
        }
        if (error != NULL) {
            return error;
        }
    }
    return NULL;
}

static const char *type_text(const char *text)
{
    const char *error = check_caps_lock();
    if (error == NULL) {
        error = each_character(text, false);
    }
    if (error != NULL) {
        return error;
    }
    begin_activity(INPUT_TYPING);
    error = each_character(text, true);
    end_activity();
    return error;
}

static const char *press_keys(const key_chord_t *chord)
{
    begin_activity(INPUT_KEYS);
    const char *error = NULL;
    if (chord->modifiers != 0 && chord->usages[0] != 0) {
        error = usb_keyboard_report(chord->modifiers, (const uint8_t[KEYS_PER_REPORT]){0});
        vTaskDelay(pdMS_TO_TICKS(KEY_HOLD_MS));
    }
    if (error == NULL) {
        error = press(chord->modifiers, chord->usages, CHORD_HOLD_MS);
    }
    if (error != NULL) {
        release_keys();
    }
    end_activity();
    return error;
}

static const char *move_mouse(const mouse_input_t *input)
{
    begin_activity(INPUT_MOUSE);
    const char *error = pointing_move_mouse(&pointing, input);
    end_activity();
    return error;
}

static const char *move_pointer(const pointer_input_t *input)
{
    begin_activity(INPUT_MOUSE);
    const char *error = pointing_move_pointer(&pointing, input);
    end_activity();
    return error;
}

static const char *set_msc_image(const char *name, image_as_t as)
{
    bool was_disc = storage_is_disc();
    if (net_enabled() && strcmp(name, "agent") != 0 && strcmp(name, "none") != 0) {
        return "turn the network for the PC off first";
    }
    const char *error = storage_set_image(name, as);
    if (was_disc != storage_is_disc()) {
        usb_reconnect();
    }
    usb_apply_mode();
    return error;
}

void device_release_inputs(void)
{
    if (pointing_holds_buttons(&pointing)) {
        pointing_release(&pointing);
        end_activity();
    }
}

void device_set_board(const board_t *new_board)
{
    board = new_board;
}

control_operations_t device_operations(void)
{
    return (control_operations_t){
        .get_status = get_status,
        .set_mode = set_mode,
        .set_layout = set_layout,
        .letter_usage = letter_usage,
        .fire_payload = fire_payload,
        .type_text = type_text,
        .press_keys = press_keys,
        .move_mouse = move_mouse,
        .move_pointer = move_pointer,
        .set_msc_image = set_msc_image,
        .list_images = storage_list_images,
        .get_network = net_get,
        .set_network = net_set,
        .scan_wifi = net_scan,
        .join_wifi = net_join,
        .forget_wifi = net_forget,
    };
}
