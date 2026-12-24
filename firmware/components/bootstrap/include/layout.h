#pragma once

#include "keys.h"

/*
 * Keyboard layout tables: layouts/de.txt and layouts/us.txt on the SD card,
 * which explain their own format. The PC reads the card at the same time, so
 * never write to it.
 */

/* One key press on the PC. `usage` is a USB HID keyboard usage, `modifiers`
 * are the KEY_MODIFIER_* bits. */
typedef struct {
    uint8_t modifiers;
    uint8_t usage;
} keystroke_t;

/* Enough for a dead key and the space that makes it print. */
#define LAYOUT_MAX_STROKES 2

/* Called once at startup. `sd_root` is the mount point, or NULL without card. */
void layout_init(const char *sd_root);
/* The strokes that print one Unicode character on the given layout. Reads its
 * table when it is first needed, on the control task. Returns NULL, or an error
 * text that the app shows to the operator. */
const char *layout_character(uint32_t character, keyboard_layout_t layout, keystroke_t strokes[LAYOUT_MAX_STROKES],
                             size_t *count);
