#include "bootstrap.h"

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

static const char *check_text(const char *text, const pc_keyboard_t *pc)
{
    for (const char *c = text; *c != '\0'; c++) {
        if ((unsigned char)*c < ' ') {
            return "text must not contain control characters";
        }
    }
    return layout_type(text, pc, NULL);
}

static const char *prepare_chord(json_t *json, int keys, letter_usage_t letter_usage, keystroke_t *stroke)
{
    key_chord_t chord = {0};
    const char *error = keys_read(json, keys, letter_usage, &chord);
    if (error != NULL) {
        return error;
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

static const char *prepare(json_t *json, int step, const pc_keyboard_t *pc, letter_usage_t letter_usage, action_t *action)
{
    int value;
    if (!find_kind(json, step, &action->kind, &value)) {
        return "every step needs exactly one of keys, text, delay";
    }
    switch (action->kind) {
    case STEP_KEYS:
        return prepare_chord(json, value, letter_usage, &action->chord);
    case STEP_TEXT:
        action->text = json_string(json, value);
        return action->text == NULL ? "text must be a string" : check_text(action->text, pc);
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

static const char *prepare_all(json_t *json, int steps, const pc_keyboard_t *pc, letter_usage_t letter_usage,
                               action_t actions[BOOTSTRAP_MAX_STEPS])
{
    int count = json->tokens[steps].size;
    for (int i = 0; i < count; i++) {
        const char *error = prepare(json, json_element(json, steps, i), pc, letter_usage, &actions[i]);
        if (error != NULL) {
            return error;
        }
        if (opens_prompt(&actions[i]) && i + 1 < count) {
            return "ctrl+shift+enter must be the last step: the person at the PC answers the prompt";
        }
    }
    return NULL;
}

static const char *perform(const action_t *action, const pc_keyboard_t *pc, const bootstrap_keyboard_t *keyboard)
{
    switch (action->kind) {
    case STEP_KEYS:
        return keyboard->press(action->chord);
    case STEP_TEXT:
        return layout_type(action->text, pc, keyboard->press);
    case STEP_DELAY:
        break;
    }
    return keyboard->wait(action->delay_ms);
}

const char *bootstrap_fire(json_t *json, int steps, const pc_keyboard_t *pc, const bootstrap_keyboard_t *keyboard)
{
    if (steps == JSON_NONE || json->tokens[steps].type != JSMN_ARRAY || json->tokens[steps].size < 1 ||
        json->tokens[steps].size > BOOTSTRAP_MAX_STEPS) {
        return "steps must be a list of 1 to 32 steps";
    }
    int count = json->tokens[steps].size;
    action_t actions[BOOTSTRAP_MAX_STEPS];
    const char *error = prepare_all(json, steps, pc, keyboard->letter_usage, actions);
    for (int i = 0; error == NULL && i < count; i++) {
        error = perform(&actions[i], pc, keyboard);
    }
    return error;
}
