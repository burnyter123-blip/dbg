#pragma once

#include "device_types.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Everything the device tells the people in front of it: the LCD and the LED. */

#define SCREEN_WIDTH 160
#define SCREEN_HEIGHT 80
#define SCREEN_ROWS 5
#define SCREEN_ROW_HEIGHT (SCREEN_HEIGHT / SCREEN_ROWS)
#define SCREEN_COLUMNS 20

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
    /* A new device can pair now. */
    bool pairing_open;
    /* Seconds until all paired devices are forgotten if the button stays down. */
    uint8_t forget_countdown;
    /* That has just happened. */
    bool forgotten;
    bool agent_connected;
    /* Data flows between app and agent. */
    bool app_attached;
    bool sd_present;
    bool volume_label_wrong;
    const char *msc_image;
    /* The PC can start from the drive. */
    bool boot_mode;
    input_activity_t input;
} screen_status_t;

typedef struct {
    char text[SCREEN_COLUMNS + 1];
    uint16_t color;
    uint16_t background;
} screen_row_t;

typedef struct {
    screen_row_t rows[SCREEN_ROWS];
} screen_t;

typedef struct {
    uint8_t red;
    uint8_t green;
    uint8_t blue;
} led_color_t;

void screen_compose(const screen_status_t *status, screen_t *screen);
led_color_t screen_led(const screen_status_t *status);
/* Pixels of one row, RGB565 with the high byte first, as the LCD wants them. */
void screen_draw_row(const screen_t *screen, int row, uint8_t pixels[SCREEN_WIDTH * SCREEN_ROW_HEIGHT * 2]);
