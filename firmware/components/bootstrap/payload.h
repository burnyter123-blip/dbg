#pragma once

#include "control.h"

/*
 * One payload file, payloads/ID.json on the SD card:
 *
 *   {"name": "...", "os": "windows" or "linux", "steps": [
 *     {"keys": ["win", "r"]},     a chord, named as in inject_hid
 *     {"delay": 500},             milliseconds
 *     {"text": "..."}]}           typed on the current layout
 *
 * Enter is only allowed as the last step. It starts the command, and whatever
 * the command brings up, such as an elevation prompt, is answered by the
 * person at the PC.
 */

#define PAYLOAD_FILE_SIZE 2048
#define PAYLOAD_MAX_STEPS 16
#define PAYLOAD_MAX_DELAY_MS 10000

typedef enum {
    STEP_KEYS,
    STEP_TEXT,
    STEP_DELAY,
} step_kind_t;

typedef struct {
    step_kind_t kind;
    int token;
} step_t;

typedef struct {
    char text[PAYLOAD_FILE_SIZE];
    json_t json;
    const char *name;
    os_mode_t os;
    step_t steps[PAYLOAD_MAX_STEPS];
    size_t step_count;
} payload_t;

/* Reads everything but the content of the steps. NULL, or what is wrong. */
const char *payload_read(payload_t *payload, const char *path);
