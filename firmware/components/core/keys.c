#include "keys.h"

#include <stdio.h>
#include <string.h>

typedef struct {
    const char *name;
    uint8_t value;
} named_key_t;

static const named_key_t MODIFIERS[] = {
    {"ctrl", KEY_MODIFIER_CTRL}, {"shift", KEY_MODIFIER_SHIFT}, {"alt", KEY_MODIFIER_ALT},
    {"gui", KEY_MODIFIER_GUI},   {"win", KEY_MODIFIER_GUI},     {"super", KEY_MODIFIER_GUI},
    {"rctrl", 0x10},             {"rshift", 0x20},              {"altgr", KEY_MODIFIER_ALTGR},
    {"rgui", 0x80},              {"ralt", KEY_MODIFIER_ALTGR},
};

static const named_key_t KEYS[] = {
    {"enter", 0x28},     {"esc", 0x29},        {"escape", 0x29},   {"backspace", 0x2a}, {"tab", 0x2b},
    {"space", 0x2c},     {"capslock", 0x39},   {"printscreen", 0x46}, {"scrolllock", 0x47}, {"pause", 0x48},
    {"insert", 0x49},    {"home", 0x4a},       {"pageup", 0x4b},   {"delete", 0x4c},    {"end", 0x4d},
    {"pagedown", 0x4e},  {"right", 0x4f},      {"left", 0x50},     {"down", 0x51},      {"up", 0x52},
    {"numlock", 0x53},   {"menu", 0x65},
};

static uint8_t find(const named_key_t *keys, size_t count, const char *name)
{
    for (size_t i = 0; i < count; i++) {
        if (strcmp(keys[i].name, name) == 0) {
            return keys[i].value;
        }
    }
    return 0;
}

static uint8_t function_key_usage(const char *name)
{
    char expected[4];
    for (int number = 1; number <= 12; number++) {
        snprintf(expected, sizeof(expected), "f%d", number);
        if (strcmp(expected, name) == 0) {
            return (uint8_t)(0x3a + number - 1);
        }
    }
    return 0;
}

static uint8_t key_usage(const char *name, letter_usage_t letter_usage)
{
    if (strlen(name) == 1) {
        char c = name[0];
        if (c >= 'a' && c <= 'z') {
            return letter_usage(c);
        }
        if (c >= '1' && c <= '9') {
            return (uint8_t)(0x1e + c - '1');
        }
        return c == '0' ? 0x27 : 0;
    }
    uint8_t usage = function_key_usage(name);
    return usage != 0 ? usage : find(KEYS, sizeof(KEYS) / sizeof(KEYS[0]), name);
}

const char *keys_add(key_chord_t *chord, const char *name, letter_usage_t letter_usage)
{
    uint8_t modifier = find(MODIFIERS, sizeof(MODIFIERS) / sizeof(MODIFIERS[0]), name);
    if (modifier != 0) {
        chord->modifiers |= modifier;
        return NULL;
    }
    uint8_t usage = key_usage(name, letter_usage);
    if (usage == 0) {
        return "unknown key name";
    }
    for (size_t i = 0; i < KEYS_PER_REPORT; i++) {
        if (chord->usages[i] == usage) {
            return NULL;
        }
        if (chord->usages[i] == 0) {
            chord->usages[i] = usage;
            return NULL;
        }
    }
    return "too many keys in one chord";
}

const char *keys_read(json_t *json, int list, letter_usage_t letter_usage, key_chord_t *chord)
{
    static const char NO_LIST[] = "keys must be a list of key names";
    if (json->tokens[list].type != JSMN_ARRAY || json->tokens[list].size == 0) {
        return NO_LIST;
    }
    const char *error = NULL;
    for (int i = 0; i < json->tokens[list].size && error == NULL; i++) {
        const char *name = json_string(json, json_element(json, list, i));
        error = name == NULL ? NO_LIST : keys_add(chord, name, letter_usage);
    }
    return error;
}
