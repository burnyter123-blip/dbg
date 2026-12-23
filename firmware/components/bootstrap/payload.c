#include "payload.h"

#include "sd_file.h"
#include <string.h>

static bool read_os(const char *name, os_mode_t *os)
{
    for (*os = OS_WINDOWS; *os <= OS_LINUX; (*os)++) {
        if (strcmp(name, os_name(*os)) == 0) {
            return true;
        }
    }
    return false;
}

static bool read_step(const json_t *json, int object, step_t *step)
{
    static const char *const NAMES[] = {[STEP_KEYS] = "keys", [STEP_TEXT] = "text", [STEP_DELAY] = "delay"};
    if (json->tokens[object].type != JSMN_OBJECT || json->tokens[object].size != 1) {
        return false;
    }
    for (step->kind = STEP_KEYS; step->kind <= STEP_DELAY; step->kind++) {
        step->token = json_member(json, object, NAMES[step->kind]);
        if (step->token != JSON_NONE) {
            return true;
        }
    }
    return false;
}

const char *payload_read(payload_t *payload, const char *path)
{
    json_t *json = &payload->json;
    size_t length;
    const char *error = sd_file_read(path, payload->text, sizeof(payload->text), &length);
    if (error != NULL) {
        return error;
    }
    if (!json_parse(json, payload->text, length)) {
        return "not a JSON object, or too many elements";
    }
    int steps = json_member(json, 0, "steps");
    payload->name = json_string(json, json_member(json, 0, "name"));
    const char *os = json_string(json, json_member(json, 0, "os"));
    if (json->tokens[0].size != 3 || payload->name == NULL || os == NULL || steps == JSON_NONE ||
        json->tokens[steps].type != JSMN_ARRAY) {
        return "it needs exactly name, os and steps";
    }
    if (payload->name[0] == '\0' || strlen(payload->name) >= PAYLOAD_NAME_SIZE) {
        return "name must have 1 to 47 bytes";
    }
    if (!read_os(os, &payload->os)) {
        return "os must be \"windows\" or \"linux\"";
    }
    if (json->tokens[steps].size < 1 || json->tokens[steps].size > PAYLOAD_MAX_STEPS) {
        return "it needs 1 to 16 steps";
    }
    payload->step_count = (size_t)json->tokens[steps].size;
    for (size_t i = 0; i < payload->step_count; i++) {
        if (!read_step(json, json_element(json, steps, (int)i), &payload->steps[i])) {
            return "every step needs exactly one of keys, text, delay";
        }
    }
    return NULL;
}
