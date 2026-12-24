#pragma once

#include "device_types.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* USB HID keyboard usages and modifier bits. */

#define KEY_MODIFIER_CTRL 0x01
#define KEY_MODIFIER_SHIFT 0x02
#define KEY_MODIFIER_ALT 0x04
#define KEY_MODIFIER_GUI 0x08
#define KEY_MODIFIER_ALTGR 0x40

#define KEYS_PER_REPORT 6

typedef struct {
    uint8_t modifiers;
    uint8_t usages[KEYS_PER_REPORT];
} key_chord_t;

/* Adds the named key ("ctrl", "f5", "a") to a chord that starts as zero.
 * Letters mean the key that prints them on the given layout. Returns NULL, or
 * why the key cannot be added. */
const char *keys_add(key_chord_t *chord, const char *name, keyboard_layout_t layout);
