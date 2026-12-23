#include "bootstrap.h"

#include "layout.h"
#include "payload.h"
#include "utf8.h"
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define USAGE_ENTER 0x28
#define SUFFIX ".json"

typedef struct {
    step_kind_t kind;
    union {
        keystroke_t chord;
        const char *text;
        uint32_t delay_ms;
    };
} action_t;

static const char *root;
static payload_t payload;

void bootstrap_init(const char *sd_root)
{
    root = sd_root;
    layout_init(sd_root);
}

const char *bootstrap_character(uint32_t character, keyboard_layout_t layout,
                                keystroke_t strokes[BOOTSTRAP_MAX_STROKES], size_t *count)
{
    return layout_character(character, layout, strokes, count);
}

/* Lower case letters, digits and -, so an id never leaves the directory. */
static bool valid_id(const char *id)
{
    size_t length = strlen(id);
    return length > 0 && length < PAYLOAD_ID_SIZE &&
           strspn(id, "abcdefghijklmnopqrstuvwxyz0123456789-") == length;
}

static const char *read_payload(const char *id)
{
    char path[160];
    snprintf(path, sizeof(path), "%s/payloads/%s" SUFFIX, root, id);
    return payload_read(&payload, path);
}

static bool id_from_file_name(const char *file_name, char id[PAYLOAD_ID_SIZE])
{
    size_t length = strlen(file_name);
    size_t suffix = strlen(SUFFIX);
    if (length <= suffix || length - suffix >= PAYLOAD_ID_SIZE || strcmp(file_name + length - suffix, SUFFIX) != 0) {
        return false;
    }
    memcpy(id, file_name, length - suffix);
    id[length - suffix] = '\0';
    return valid_id(id);
}

static int compare_ids(const void *left, const void *right)
{
    return strcmp(((const payload_info_t *)left)->id, ((const payload_info_t *)right)->id);
}

size_t bootstrap_list(payload_info_t *payloads, size_t capacity)
{
    if (root == NULL) {
        return 0;
    }
    char path[160];
    snprintf(path, sizeof(path), "%s/payloads", root);
    DIR *directory = opendir(path);
    if (directory == NULL) {
        return 0;
    }
    size_t count = 0;
    const struct dirent *file;
    while (count < capacity && (file = readdir(directory)) != NULL) {
        payload_info_t *info = &payloads[count];
        if (id_from_file_name(file->d_name, info->id) && read_payload(info->id) == NULL) {
            strcpy(info->name, payload.name);
            info->os = payload.os;
            count++;
        }
    }
    closedir(directory);
    /* The directory has its files in the order they were copied. */
    qsort(payloads, count, sizeof(payloads[0]), compare_ids);
    return count;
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

static const char *prepare_chord(int keys, keyboard_layout_t layout, keystroke_t *stroke)
{
    json_t *json = &payload.json;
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
    if (chord.usages[0] == 0 || chord.usages[1] != 0) {
        return "keys must have exactly one key besides ctrl, shift, alt, win";
    }
    *stroke = (keystroke_t){.modifiers = chord.modifiers, .usage = chord.usages[0]};
    return NULL;
}

/* Decodes the step's strings in place, so it runs once per read payload. */
static const char *prepare(const step_t *step, keyboard_layout_t layout, action_t *action)
{
    action->kind = step->kind;
    switch (step->kind) {
    case STEP_KEYS:
        return prepare_chord(step->token, layout, &action->chord);
    case STEP_TEXT:
        action->text = json_string(&payload.json, step->token);
        return action->text == NULL ? "text must be a string" : check_text(action->text, layout);
    case STEP_DELAY:
        break;
    }
    long delay;
    if (!json_integer(&payload.json, step->token, 0, PAYLOAD_MAX_DELAY_MS, &delay)) {
        return "delay must be 0 to 10000 milliseconds";
    }
    action->delay_ms = (uint32_t)delay;
    return NULL;
}

static const char *prepare_all(keyboard_layout_t layout, action_t actions[PAYLOAD_MAX_STEPS])
{
    for (size_t i = 0; i < payload.step_count; i++) {
        const char *error = prepare(&payload.steps[i], layout, &actions[i]);
        if (error != NULL) {
            return error;
        }
        bool enter = actions[i].kind == STEP_KEYS && actions[i].chord.usage == USAGE_ENTER;
        if (enter && i + 1 < payload.step_count) {
            return "enter must be the last step";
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

static const char *payload_error(const char *error)
{
    static char text[128];
    snprintf(text, sizeof(text), "payload: %s", error);
    return text;
}

const char *bootstrap_fire(const char *id, os_mode_t os, keyboard_layout_t layout,
                           const bootstrap_keyboard_t *keyboard)
{
    if (root == NULL) {
        return "there is no SD card with payloads";
    }
    if (!valid_id(id)) {
        return "payload ids have up to 31 lower case letters, digits and -";
    }
    const char *error = read_payload(id);
    if (error != NULL) {
        return payload_error(error);
    }
    if (payload.os != os) {
        return payload.os == OS_WINDOWS ? "this payload is for Windows, but the device is set to Linux"
                                        : "this payload is for Linux, but the device is set to Windows";
    }
    action_t actions[PAYLOAD_MAX_STEPS];
    error = prepare_all(layout, actions);
    if (error != NULL) {
        return payload_error(error);
    }
    for (size_t i = 0; i < payload.step_count; i++) {
        error = perform(&actions[i], layout, keyboard);
        if (error != NULL) {
            return error;
        }
    }
    return NULL;
}
