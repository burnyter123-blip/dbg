#pragma once

#include <stdbool.h>
#include <stdint.h>

#define BUTTON_HOLD_MS 10000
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
uint8_t button_countdown(const button_t *button, uint32_t now_ms);
