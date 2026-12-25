#pragma once

#include "keys.h"

typedef struct {
    uint8_t modifiers;
    uint8_t usage;
} keystroke_t;

#define LAYOUT_MAX_STROKES 2

void layout_init(const char *sd_root);
const char *layout_character(uint32_t character, keyboard_layout_t layout, keystroke_t strokes[LAYOUT_MAX_STROKES],
                             size_t *count);
