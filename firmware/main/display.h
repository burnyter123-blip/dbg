#pragma once

#include "board.h"

/* Starts the task that keeps the LCD and the LED up to date, if there are any.
 * Both must stay valid. */
void display_start(const board_display_t *display, const board_led_t *led);
