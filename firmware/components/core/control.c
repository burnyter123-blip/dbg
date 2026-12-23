#include "control.h"

#include <assert.h>
#include <limits.h>
#include <string.h>

typedef const char *(*handler_t)(control_t *control, int params, json_writer_t *result);

const char *os_name(os_mode_t os)
{
    return os == OS_WINDOWS ? "windows" : "linux";
}

const char *layout_name(keyboard_layout_t layout)
{
    return layout == LAYOUT_DE ? "de" : "us";
}

static char *string_param(control_t *control, int params, const char *name)
{
    return json_string(&control->json, json_member(&control->json, params, name));
}

static const char *get_status(control_t *control, int params, json_writer_t *result)
{
    (void)params;
    control_status_t status;
    control->operations.get_status(control->operations.context, &status);
    json_write(result, "{\"os\":\"%s\",\"layout\":\"%s\",\"agent_connected\":%s,\"msc_image\":", os_name(status.os),
               layout_name(status.layout), status.agent_connected ? "true" : "false");
    json_write_string(result, status.msc_image);
    json_write(result, ",\"firmware\":");
    json_write_string(result, status.firmware);
    json_write(result, ",\"sd_present\":%s}", status.sd_present ? "true" : "false");
    return NULL;
}

static const char *list_payloads(control_t *control, int params, json_writer_t *result)
{
    (void)params;
    size_t count = control->operations.list_payloads(control->operations.context, control->payloads,
                                                     CONTROL_MAX_PAYLOADS);
    assert(count <= CONTROL_MAX_PAYLOADS);
    json_write(result, "{\"payloads\":[");
    for (size_t i = 0; i < count; i++) {
        const payload_info_t *payload = &control->payloads[i];
        json_write(result, "%s{\"id\":", i > 0 ? "," : "");
        json_write_string(result, payload->id);
        json_write(result, ",\"name\":");
        json_write_string(result, payload->name);
        json_write(result, ",\"os\":\"%s\"}", os_name(payload->os));
    }
    json_write(result, "]}");
    return NULL;
}

static const char *set_mode(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *name = string_param(control, params, "os");
    for (os_mode_t os = OS_WINDOWS; name != NULL && os <= OS_LINUX; os++) {
        if (strcmp(name, os_name(os)) == 0) {
            control->operations.set_mode(control->operations.context, os);
            return NULL;
        }
    }
    return "os must be \"windows\" or \"linux\"";
}

static const char *set_layout(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *name = string_param(control, params, "layout");
    for (keyboard_layout_t layout = LAYOUT_DE; name != NULL && layout <= LAYOUT_US; layout++) {
        if (strcmp(name, layout_name(layout)) == 0) {
            control->operations.set_layout(control->operations.context, layout);
            return NULL;
        }
    }
    return "layout must be \"de\" or \"us\"";
}

static const char *fire_payload(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *id = string_param(control, params, "id");
    if (id == NULL) {
        return "id must be a string";
    }
    return control->operations.fire_payload(control->operations.context, id);
}

static const char *inject_text(control_t *control, int token)
{
    const char *text = json_string(&control->json, token);
    if (text == NULL) {
        return "text must be a string";
    }
    return control->operations.type_text(control->operations.context, text);
}

static const char *inject_keys(control_t *control, int token)
{
    if (control->json.tokens[token].type != JSMN_ARRAY || control->json.tokens[token].size == 0) {
        return "keys must be a list of key names";
    }
    control_status_t status;
    control->operations.get_status(control->operations.context, &status);
    key_chord_t chord = {0};
    for (int i = 0; i < control->json.tokens[token].size; i++) {
        const char *name = json_string(&control->json, json_element(&control->json, token, i));
        if (name == NULL) {
            return "keys must be a list of key names";
        }
        const char *error = keys_add(&chord, name, status.layout);
        if (error != NULL) {
            return error;
        }
    }
    return control->operations.press_keys(control->operations.context, &chord);
}

static bool optional_integer(control_t *control, int object, const char *name, long minimum, long maximum, long *value)
{
    int token = json_member(&control->json, object, name);
    *value = 0;
    return token == JSON_NONE || json_integer(&control->json, token, minimum, maximum, value);
}

static const char *inject_mouse(control_t *control, int token)
{
    long dx, dy, wheel, buttons;
    if (control->json.tokens[token].type != JSMN_OBJECT ||
        !optional_integer(control, token, "dx", -INT16_MAX, INT16_MAX, &dx) ||
        !optional_integer(control, token, "dy", -INT16_MAX, INT16_MAX, &dy) ||
        !optional_integer(control, token, "wheel", -INT8_MAX, INT8_MAX, &wheel) ||
        !optional_integer(control, token, "buttons", 0, 7, &buttons)) {
        return "mouse needs integers: dx, dy (up to 32767), wheel (up to 127), buttons (0 to 7)";
    }
    mouse_input_t input = {
        .dx = (int16_t)dx, .dy = (int16_t)dy, .wheel = (int8_t)wheel, .buttons = (uint8_t)buttons};
    return control->operations.move_mouse(control->operations.context, &input);
}

static const char *inject_pointer(control_t *control, int token)
{
    long x, y, wheel, buttons;
    if (control->json.tokens[token].type != JSMN_OBJECT ||
        !json_integer(&control->json, json_member(&control->json, token, "x"), 0, POINTER_MAXIMUM, &x) ||
        !json_integer(&control->json, json_member(&control->json, token, "y"), 0, POINTER_MAXIMUM, &y) ||
        !optional_integer(control, token, "wheel", -INT8_MAX, INT8_MAX, &wheel) ||
        !optional_integer(control, token, "buttons", 0, 7, &buttons)) {
        return "pointer needs integers: x, y (both required, 0 to 32767), wheel (up to 127), buttons (0 to 7)";
    }
    pointer_input_t input = {
        .x = (uint16_t)x, .y = (uint16_t)y, .wheel = (int8_t)wheel, .buttons = (uint8_t)buttons};
    return control->operations.move_pointer(control->operations.context, &input);
}

static const char *inject_hid(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    int text = json_member(&control->json, params, "text");
    int keys = json_member(&control->json, params, "keys");
    int mouse = json_member(&control->json, params, "mouse");
    int pointer = json_member(&control->json, params, "pointer");
    if ((text != JSON_NONE) + (keys != JSON_NONE) + (mouse != JSON_NONE) + (pointer != JSON_NONE) != 1) {
        return "give exactly one of text, keys, mouse, pointer";
    }
    if (text != JSON_NONE) {
        return inject_text(control, text);
    }
    if (keys != JSON_NONE) {
        return inject_keys(control, keys);
    }
    return mouse != JSON_NONE ? inject_mouse(control, mouse) : inject_pointer(control, pointer);
}

static const char *set_msc_image(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *image = string_param(control, params, "image");
    if (image == NULL) {
        return "image must be a string";
    }
    return control->operations.set_msc_image(control->operations.context, image);
}

static const struct {
    const char *method;
    handler_t handle;
} HANDLERS[] = {
    {"get_status", get_status}, {"list_payloads", list_payloads}, {"set_mode", set_mode},
    {"set_layout", set_layout}, {"fire_payload", fire_payload},   {"inject_hid", inject_hid},
    {"set_msc_image", set_msc_image},
};

static handler_t find_handler(const char *method)
{
    for (size_t i = 0; i < sizeof(HANDLERS) / sizeof(HANDLERS[0]); i++) {
        if (strcmp(HANDLERS[i].method, method) == 0) {
            return HANDLERS[i].handle;
        }
    }
    return NULL;
}

/* Writes the result, or returns the error and leaves the writer untouched. */
static const char *run(control_t *control, json_writer_t *writer)
{
    const char *method = string_param(control, 0, "method");
    if (method == NULL) {
        return "method must be a string";
    }
    handler_t handle = find_handler(method);
    if (handle == NULL) {
        return "unknown method";
    }
    size_t start = writer->length;
    const char *error = handle(control, json_member(&control->json, 0, "params"), writer);
    if (error == NULL && writer->length == start) {
        json_write(writer, "{}");
    }
    return error;
}

size_t control_handle(control_t *control, char *request, size_t length, char *reply, size_t capacity)
{
    json_writer_t writer = {.data = reply, .capacity = capacity};
    long id;
    bool parsed = json_parse(&control->json, request, length);
    if (!parsed || !json_integer(&control->json, json_member(&control->json, 0, "id"), 0, INT32_MAX, &id)) {
        json_write(&writer, "{\"id\":null,\"error\":\"%s\"}",
                   parsed ? "id must be a non-negative integer" : "not a JSON object, or too many elements");
        return writer.length;
    }
    json_write(&writer, "{\"id\":%ld,", id);
    size_t start = writer.length;
    json_write(&writer, "\"result\":");
    const char *error = run(control, &writer);
    json_write(&writer, "}");
    if (writer.overflow) {
        error = "the reply is too long";
        writer.overflow = false;
    }
    if (error != NULL) {
        writer.length = start;
        json_write(&writer, "\"error\":");
        json_write_string(&writer, error);
        json_write(&writer, "}");
    }
    assert(!writer.overflow);
    return writer.length;
}
