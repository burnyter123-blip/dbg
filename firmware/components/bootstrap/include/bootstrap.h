#pragma once

#include "json.h"
#include "layout.h"

/*
 * Types what the app sends. Runs on the control task and may block.
 *
 * Payloads only type what the operator started from the app. They must not
 * confirm UAC or other elevation prompts; the person at the PC does that.
 */

/* The device's keyboard, given to bootstrap_fire(). Both functions fail once
 * typing has to stop (the app disconnected, the PC does not take input); the
 * payload must then return that error at once. */
typedef struct {
    const char *(*press)(keystroke_t stroke);
    const char *(*wait)(uint32_t milliseconds);
} bootstrap_keyboard_t;

#define BOOTSTRAP_MAX_STEPS 32
#define BOOTSTRAP_MAX_DELAY_MS 10000

/* Types the payload and returns when it is done. `steps` is the token of a list:
 *
 *   {"keys": ["win", "r"]}     a chord, named as in inject_hid
 *   {"delay": 500}             milliseconds
 *   {"text": "..."}            typed on the current layout
 *
 * All steps are checked before the first key is pressed. Ctrl+Shift+Enter opens
 * an elevation prompt, so nothing may follow it. Returns NULL, or an error text
 * that the app shows to the operator. */
const char *bootstrap_fire(json_t *json, int steps, keyboard_layout_t layout, const bootstrap_keyboard_t *keyboard);
