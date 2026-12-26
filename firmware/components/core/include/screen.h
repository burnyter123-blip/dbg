#pragma once

#include "device_types.h"
#include <stdbool.h>
#include <stdint.h>

#define SCREEN_WIDTH 160
#define SCREEN_HEIGHT 80
#define SCREEN_BAND_HEIGHT 16
#define SCREEN_MAX_SCALE 4
#define SCREEN_SLOTS 4
#define SCREEN_SHORT_TEXT 24
#define SCREEN_LONG_TEXT 72
#define SCREEN_NO_PROGRESS 255

typedef enum {
    INPUT_NONE,
    INPUT_TYPING,
    INPUT_KEYS,
    INPUT_MOUSE,
} input_activity_t;

typedef enum {
    BLE_ADVERTISING,
    BLE_SECURING,
    BLE_CONNECTED,
} ble_state_t;

typedef struct {
    os_mode_t os;
    keyboard_layout_t layout;
    const char *firmware;
    const char *device_name;
    ble_state_t ble;
    bool pairing_open;
    uint8_t forget_countdown;
    bool forgotten;
    bool agent_connected;
    bool app_attached;
    bool network_enabled;
    const char *network_state;
    const char *network_name;
    bool sd_present;
    bool agents_missing;
    const char *msc_image;
    bool boot_mode;
    bool boot_is_disc;
    input_activity_t input;
} screen_status_t;

typedef enum {
    SETUP_WAITING,
    SETUP_CONNECTED,
    SETUP_FORMATTING,
    SETUP_COMPARING,
    SETUP_WRITING,
    SETUP_CHECKING,
    SETUP_PROBLEM,
    SETUP_DONE,
} setup_step_t;

typedef struct {
    setup_step_t step;
    char file[SCREEN_SHORT_TEXT];
    uint32_t bytes_done;
    uint32_t bytes_total;
    const char *problem;
} setup_status_t;

typedef enum {
    VIEW_STATUS,
    VIEW_ALERT,
    VIEW_PROGRESS,
    VIEW_SPLASH,
} screen_view_t;

typedef enum {
    TONE_PLAIN,
    TONE_GOOD,
    TONE_WARN,
    TONE_BAD,
} screen_tone_t;

typedef enum {
    SIGN_NONE,
    SIGN_BLUETOOTH,
    SIGN_MONITOR,
    SIGN_CARD,
    SIGN_WIFI,
    SIGN_KEYBOARD,
    SIGN_MOUSE,
    SIGN_TRASH,
    SIGN_CHECK,
    SIGN_ALERT,
    SIGN_DOWNLOAD,
} screen_sign_t;

typedef enum {
    LAMP_OFF,
    LAMP_ON,
    LAMP_WARN,
} screen_lamp_t;

typedef struct {
    uint8_t sign;
    uint8_t lamp;
} screen_slot_t;

typedef struct {
    uint8_t view;
    uint8_t tone;
    uint8_t sign;
    uint8_t percent;
    bool shows_windows;
    char name[SCREEN_SHORT_TEXT];
    char corner[SCREEN_SHORT_TEXT];
    char headline[SCREEN_SHORT_TEXT];
    char detail[SCREEN_LONG_TEXT];
    screen_slot_t slots[SCREEN_SLOTS];
} screen_t;

typedef struct {
    uint8_t red;
    uint8_t green;
    uint8_t blue;
} led_color_t;

void screen_compose(const screen_status_t *status, screen_t *screen);
led_color_t screen_led(const screen_status_t *status);
void screen_compose_setup(const setup_status_t *status, const char *firmware, screen_t *screen);
void screen_compose_splash(const char *firmware, screen_t *screen);
void screen_compose_card_lock(screen_t *screen);
led_color_t screen_setup_led(const setup_status_t *status);

typedef struct {
    int scale;
    int x, y, width, height;
} screen_area_t;

screen_area_t screen_fit(int display_width, int display_height);
void screen_draw_line(const screen_t *screen, int scale, int line, uint8_t *pixels);
