#pragma once

#include "json.h"

/* What differs between boards. It comes from a JSON text in the flash partition
 * "board", see section 3 of ARCHITECTURE.md. */

#define BOARD_JSON_MAX 2048
/* One more, to notice a longer text. */
#define BOARD_TEXT_SIZE (BOARD_JSON_MAX + 1)
#define BOARD_NAME_MAX 40
#define BOARD_NO_PIN (-1)

typedef enum {
    DISPLAY_NONE,
    DISPLAY_ST7735,
    DISPLAY_ST7789,
} display_driver_t;

typedef struct {
    display_driver_t driver;
    /* As seen, after the rotation. */
    int width, height;
    int offset_x, offset_y;
    bool swap_xy, mirror_x, mirror_y;
    bool bgr, invert;
    int clock_mhz;
    int mosi, clk, dc;
    /* These may be BOARD_NO_PIN. */
    int cs, reset, backlight;
    int backlight_on;
} board_display_t;

typedef enum {
    LED_NONE,
    LED_APA102,
    LED_WS2812,
} led_type_t;

typedef struct {
    led_type_t type;
    int data;
    int clock; /* APA102 only */
} board_led_t;

typedef enum {
    SD_NONE,
    SD_SDMMC,
    SD_SPI,
} sd_type_t;

typedef struct {
    sd_type_t type;
    int clk;
    /* SDMMC. With one data line, d1 to d3 are BOARD_NO_PIN. */
    int cmd, d0, d1, d2, d3;
    /* SPI */
    int mosi, miso, cs;
} board_sd_t;

typedef struct {
    char name[BOARD_NAME_MAX + 1];
    int button;
    board_display_t display;
    board_led_t led;
    board_sd_t sd;
    /* Empty, or why the configuration cannot be used. There is no display, LED
     * and SD card then, and the button is BOOT. */
    char problem[96];
} board_t;

/* `text` is the start of the partition and is modified. Erased flash stands for
 * the LILYGO T-Dongle-S3. `json` is only needed during the call. */
void board_read(board_t *board, json_t *json, char text[BOARD_TEXT_SIZE]);
void board_set_problem(board_t *board, const char *problem);
