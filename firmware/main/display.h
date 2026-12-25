#pragma once

#include "board.h"
#include "screen.h"

typedef void (*display_source_t)(screen_t *screen, led_color_t *led);

void display_device_status(screen_t *screen, led_color_t *led);

void display_start(const board_display_t *display, const board_led_t *led, display_source_t source);
