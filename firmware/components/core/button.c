#include "button.h"

button_event_t button_update(button_t *button, bool pressed, uint32_t now_ms)
{
    if (!pressed || !button->pressed) {
        bool begins = pressed;
        *button = (button_t){.pressed = pressed, .pressed_at = now_ms};
        return begins ? BUTTON_PRESSED : BUTTON_NOTHING;
    }
    if (!button->held && now_ms - button->pressed_at >= BUTTON_HOLD_MS) {
        button->held = true;
        return BUTTON_HELD;
    }
    return BUTTON_NOTHING;
}

uint8_t button_countdown(const button_t *button, uint32_t now_ms)
{
    uint32_t held_ms = now_ms - button->pressed_at;
    if (!button->pressed || button->held || held_ms < BUTTON_COUNTDOWN_AFTER_MS || held_ms >= BUTTON_HOLD_MS) {
        return 0;
    }
    return (uint8_t)((BUTTON_HOLD_MS - held_ms + 999) / 1000);
}
