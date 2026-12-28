#pragma once

#include "json.h"

#define BOARD_JSON_MAX 2048
#define BOARD_TEXT_SIZE (BOARD_JSON_MAX + 1)
#define BOARD_NAME_MAX 40
#define BOARD_PROBLEM_SIZE 96
#define BOARD_NO_PIN (-1)

typedef enum {
    DISPLAY_NONE,
    DISPLAY_ST7735,
    DISPLAY_ST7789,
} display_driver_t;

typedef struct {
    display_driver_t driver;
    int width, height;
    int offset_x, offset_y;
    bool swap_xy, mirror_x, mirror_y;
    bool bgr, invert;
    int clock_mhz;
    int mosi, clk, dc;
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
    int clock;
} board_led_t;

typedef enum {
    SD_NONE,
    SD_SDMMC,
    SD_SPI,
} sd_type_t;

typedef struct {
    sd_type_t type;
    int clk;
    int cmd, d0, d1, d2, d3;
    int mosi, miso, cs;
} board_sd_t;

typedef struct {
    char name[BOARD_NAME_MAX + 1];
    int button;
    board_display_t display;
    board_led_t led;
    board_sd_t sd;
    char problem[BOARD_PROBLEM_SIZE];
} board_t;

void board_read(board_t *board, json_t *json, char text[BOARD_TEXT_SIZE]);
void board_set_problem(board_t *board, const char *problem);
