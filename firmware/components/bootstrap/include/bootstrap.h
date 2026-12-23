#pragma once

#include "control.h"

/*
 * Bootstrap payloads and keyboard layout tables, both read from the microSD.
 *
 * All functions run on the control task, one at a time, and may block. The SD
 * card is mounted read-only in effect: the PC reads it at the same time, so
 * never write to it. Functions that can fail return NULL on success, or an
 * error text that the app shows to the operator.
 *
 * Payloads only type what the operator started from the app. They must not
 * confirm UAC or other elevation prompts; the person at the PC does that.
 */

/* One key press on the PC. `usage` is a USB HID keyboard usage, `modifiers`
 * are the KEY_MODIFIER_* bits (0x40 is AltGr). */
typedef struct {
    uint8_t modifiers;
    uint8_t usage;
} keystroke_t;

/* Enough for a dead key and the space that makes it print. */
#define BOOTSTRAP_MAX_STROKES 2

/* The device's keyboard, given to bootstrap_fire(). Both functions fail once
 * typing has to stop (the app disconnected, the PC does not take input); the
 * payload must then return that error at once. */
typedef struct {
    const char *(*press)(keystroke_t stroke);
    const char *(*wait)(uint32_t milliseconds);
} bootstrap_keyboard_t;

/* Called once at startup. `sd_root` is the mount point, or NULL without card. */
void bootstrap_init(const char *sd_root);

/* Fills in at most `capacity` payloads and returns how many. */
size_t bootstrap_list(payload_info_t *payloads, size_t capacity);

/* Types the payload and returns when it is done. */
const char *bootstrap_fire(const char *id, os_mode_t os, keyboard_layout_t layout,
                           const bootstrap_keyboard_t *keyboard);

/* The strokes that print one Unicode character on the given layout. Used for
 * the text of inject_hid, and meant for bootstrap_fire() as well. */
const char *bootstrap_character(uint32_t character, keyboard_layout_t layout,
                                keystroke_t strokes[BOOTSTRAP_MAX_STROKES], size_t *count);
