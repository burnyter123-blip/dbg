#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * The button of the device: a press lets a new device pair, and holding it for
 * ten seconds makes the dongle forget all paired devices.
 */

#define BUTTON_HOLD_MS 10000
/* A press this long may be meant to become a long one. */
#define BUTTON_COUNTDOWN_AFTER_MS 2000

typedef struct {
    bool pressed;
    bool held;
    uint32_t pressed_at;
} button_t;

typedef enum {
    BUTTON_NOTHING,
    BUTTON_PRESSED,
    BUTTON_HELD,
} button_event_t;

button_event_t button_update(button_t *button, bool pressed, uint32_t now_ms);
/* Seconds until BUTTON_HELD, or zero if there is nothing to count down. */
uint8_t button_countdown(const button_t *button, uint32_t now_ms);
