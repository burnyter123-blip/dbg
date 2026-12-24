#include "bootstrap.h"

#include "layout.h"
#include "utf8.h"
#include <stdio.h>

#define USAGE_ENTER 0x28
#define ADMINISTRATOR (KEY_MODIFIER_CTRL | KEY_MODIFIER_SHIFT)

typedef enum {
    STEP_KEYS,
    STEP_TEXT,
    STEP_DELAY,
} step_kind_t;

typedef struct {
    step_kind_t kind;
    union {
        keystroke_t chord;
        const char *text;
        uint32_t delay_ms;
    };
} action_t;

void bootstrap_init(const char *sd_root)
{
    layout_init(sd_root);
}

const char *bootstrap_character(uint32_t character, keyboard_layout_t layout,
                                keystroke_t strokes[BOOTSTRAP_MAX_STROKES], size_t *count)
{
    return layout_character(character, layout, strokes, count);
}

static const char *check_text(const char *text, keyboard_layout_t layout)
{
    while (*text != '\0') {
        uint32_t character;
        keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
        size_t count;
        if (!utf8_next(&text, &character)) {
            return "text is not valid UTF-8";
        }
        if (character < ' ') {
            return "text must not contain control characters";
        }
        const char *error = layout_character(character, layout, strokes, &count);
        if (error != NULL) {
            return error;
        }
    }
    return NULL;
}

static const char *prepare_chord(json_t *json, int keys, keyboard_layout_t layout, keystroke_t *stroke)
{
    if (json->tokens[keys].type != JSMN_ARRAY || json->tokens[keys].size == 0) {
        return "keys must be a list of key names";
    }
    key_chord_t chord = {0};
    for (int i = 0; i < json->tokens[keys].size; i++) {
        const char *name = json_string(json, json_element(json, keys, i));
        if (name == NULL) {
            return "keys must be a list of key names";
        }
        const char *error = keys_add(&chord, name, layout);
        if (error != NULL) {
            return error;
        }
    }
    if (chord.usages[1] != 0) {
        return "keys must have at most one key besides ctrl, shift, alt, win";
    }
    *stroke = (keystroke_t){.modifiers = chord.modifiers, .usage = chord.usages[0]};
    return NULL;
}

static bool find_kind(const json_t *json, int step, step_kind_t *kind, int *value)
{
    static const char *const NAMES[] = {[STEP_KEYS] = "keys", [STEP_TEXT] = "text", [STEP_DELAY] = "delay"};
    if (json->tokens[step].type != JSMN_OBJECT || json->tokens[step].size != 1) {
        return false;
    }
    for (*kind = STEP_KEYS; *kind <= STEP_DELAY; (*kind)++) {
        *value = json_member(json, step, NAMES[*kind]);
        if (*value != JSON_NONE) {
            return true;
        }
    }
    return false;
}

/* Decodes the step's strings in place, so it runs once per step. */
static const char *prepare(json_t *json, int step, keyboard_layout_t layout, action_t *action)
{
    int value;
    if (!find_kind(json, step, &action->kind, &value)) {
        return "every step needs exactly one of keys, text, delay";
    }
    switch (action->kind) {
    case STEP_KEYS:
        return prepare_chord(json, value, layout, &action->chord);
    case STEP_TEXT:
        action->text = json_string(json, value);
        return action->text == NULL ? "text must be a string" : check_text(action->text, layout);
    case STEP_DELAY:
        break;
    }
    long delay;
    if (!json_integer(json, value, 0, BOOTSTRAP_MAX_DELAY_MS, &delay)) {
        return "delay must be 0 to 10000 milliseconds";
    }
    action->delay_ms = (uint32_t)delay;
    return NULL;
}

static bool opens_prompt(const action_t *action)
{
    return action->kind == STEP_KEYS && action->chord.usage == USAGE_ENTER &&
           (action->chord.modifiers & ADMINISTRATOR) == ADMINISTRATOR;
}

static const char *prepare_all(json_t *json, int steps, keyboard_layout_t layout,
                               action_t actions[BOOTSTRAP_MAX_STEPS])
{
    int count = json->tokens[steps].size;
    for (int i = 0; i < count; i++) {
        const char *error = prepare(json, json_element(json, steps, i), layout, &actions[i]);
        if (error != NULL) {
            return error;
        }
        if (opens_prompt(&actions[i]) && i + 1 < count) {
            return "ctrl+shift+enter must be the last step: the person at the PC answers the prompt";
        }
    }
    return NULL;
}

static const char *type_text(const char *text, keyboard_layout_t layout, const bootstrap_keyboard_t *keyboard)
{
    while (*text != '\0') {
        uint32_t character;
        keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
        size_t count;
        /* check_text() has seen every character, so neither call can fail. */
        utf8_next(&text, &character);
        layout_character(character, layout, strokes, &count);
        for (size_t i = 0; i < count; i++) {
            const char *error = keyboard->press(strokes[i]);
            if (error != NULL) {
                return error;
            }
        }
    }
    return NULL;
}

static const char *perform(const action_t *action, keyboard_layout_t layout, const bootstrap_keyboard_t *keyboard)
{
    switch (action->kind) {
    case STEP_KEYS:
        return keyboard->press(action->chord);
    case STEP_TEXT:
        return type_text(action->text, layout, keyboard);
    case STEP_DELAY:
        break;
    }
    return keyboard->wait(action->delay_ms);
}

const char *bootstrap_fire(json_t *json, int steps, keyboard_layout_t layout, const bootstrap_keyboard_t *keyboard)
{
    if (steps == JSON_NONE || json->tokens[steps].type != JSMN_ARRAY || json->tokens[steps].size < 1 ||
        json->tokens[steps].size > BOOTSTRAP_MAX_STEPS) {
        return "steps must be a list of 1 to 32 steps";
    }
    int count = json->tokens[steps].size;
    action_t actions[BOOTSTRAP_MAX_STEPS];
    const char *error = prepare_all(json, steps, layout, actions);
    for (int i = 0; error == NULL && i < count; i++) {
        error = perform(&actions[i], layout, keyboard);
    }
    return error;
}
