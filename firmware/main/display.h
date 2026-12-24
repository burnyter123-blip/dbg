#pragma once

#include "board.h"
#include "screen.h"

/* Says what to show now. */
typedef void (*display_source_t)(screen_t *screen, led_color_t *led);

/* The source in normal operation. */
void display_device_status(screen_t *screen, led_color_t *led);

/* Starts the task that keeps the LCD and the LED up to date, if there are any.
 * Both must stay valid. */
void display_start(const board_display_t *display, const board_led_t *led, display_source_t source);
