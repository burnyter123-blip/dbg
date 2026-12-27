#pragma once

#include "json.h"
#include "layout.h"

typedef struct {
    const char *(*press)(keystroke_t stroke);
    const char *(*wait)(uint32_t milliseconds);
    letter_usage_t letter_usage;
} bootstrap_keyboard_t;

#define BOOTSTRAP_MAX_STEPS 32
#define BOOTSTRAP_MAX_DELAY_MS 10000

const char *bootstrap_fire(json_t *json, int steps, const pc_keyboard_t *pc, const bootstrap_keyboard_t *keyboard);
