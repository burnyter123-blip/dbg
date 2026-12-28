#pragma once

#include "device_types.h"
#include "json.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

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

typedef uint8_t (*letter_usage_t)(char letter);

const char *keys_add(key_chord_t *chord, const char *name, letter_usage_t letter_usage);
const char *keys_read(json_t *json, int list, letter_usage_t letter_usage, key_chord_t *chord);
