#pragma once

#include "keys.h"

typedef struct {
    uint8_t modifiers;
    uint8_t usage;
} keystroke_t;

typedef const char *(*press_t)(keystroke_t stroke);

typedef struct {
    const char *layout;
    os_mode_t os;
} pc_keyboard_t;

#define LAYOUT_MAX_STROKES 2
#define LAYOUT_NAME_SIZE 10

void layout_init(const char *sd_root);
const char *const *layout_names(int *count);
const char *layout_find(const char *name, const char **error);
const char *layout_character(uint32_t character, const pc_keyboard_t *pc, keystroke_t strokes[LAYOUT_MAX_STROKES], size_t *count);
const char *layout_type(const char *text, const pc_keyboard_t *pc, press_t press);
uint8_t layout_letter_usage(char letter, const pc_keyboard_t *pc);
