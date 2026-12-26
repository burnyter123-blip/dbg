#include "control.h"

#include <assert.h>
#include <inttypes.h>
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

static void write_optional(json_writer_t *writer, const char *text)
{
    if (text == NULL || text[0] == '\0') {
        json_write(writer, "null");
    } else {
        json_write_string(writer, text);
    }
}

void control_write_network(json_writer_t *writer, const control_network_t *network)
{
    json_write(writer, "{\"enabled\":%s,\"state\":\"%s\",\"ssid\":", network->enabled ? "true" : "false", network->state);
    write_optional(writer, network->ssid);
    if (network->has_signal) {
        json_write(writer, ",\"signal\":%d", network->signal);
    } else {
        json_write(writer, ",\"signal\":null");
    }
    json_write(writer, ",\"problem\":");
    write_optional(writer, network->problem);
    json_write(writer, ",\"uplink\":");
    write_optional(writer, network->uplink);
    json_write(writer, ",\"address\":\"%s\",\"prefix\":%d,\"dhcp\":%s,\"dns\":\"%s\",\"saved\":[", network->address,
               network->prefix, network->dhcp ? "true" : "false", network->dns);
    for (int i = 0; i < network->saved_count; i++) {
        json_write(writer, i > 0 ? "," : "");
        json_write_string(writer, network->saved[i]);
    }
    json_write(writer, "]}");
}

size_t control_network_event(const control_network_t *network, char *event, size_t capacity)
{
    json_writer_t writer = {.data = event, .capacity = capacity};
    json_write(&writer, "{\"event\":\"network_changed\",\"network\":");
    control_write_network(&writer, network);
    json_write(&writer, "}");
    return writer.overflow ? 0 : writer.length;
}

static const char *get_status(control_t *control, int params, json_writer_t *result)
{
    (void)params;
    control_status_t status;
    control->operations.get_status(&status);
    json_write(result, "{\"os\":\"%s\",\"layout\":\"%s\",\"agent_connected\":%s,\"msc_image\":", os_name(status.os),
               layout_name(status.layout), status.agent_connected ? "true" : "false");
    json_write_string(result, status.msc_image);
    json_write(result, ",\"msc_as\":\"%s\",\"firmware\":", status.msc_is_disc ? "disc" : "disk");
    json_write_string(result, status.firmware);
    json_write(result, ",\"sd_present\":%s,\"board\":", status.sd_present ? "true" : "false");
    json_write_string(result, status.board);
    if (status.board_problem[0] != '\0') {
        json_write(result, ",\"board_problem\":");
        json_write_string(result, status.board_problem);
    }
    control_network_t network;
    control->operations.get_network(&network);
    json_write(result, ",\"network\":");
    control_write_network(result, &network);
    json_write(result, "}");
    return NULL;
}

static const char *set_mode(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *name = string_param(control, params, "os");
    for (os_mode_t os = OS_WINDOWS; name != NULL && os <= OS_LINUX; os++) {
        if (strcmp(name, os_name(os)) == 0) {
            control->operations.set_mode(os);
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
            control->operations.set_layout(layout);
            return NULL;
        }
    }
    return "layout must be \"de\" or \"us\"";
}

static const char *fire_payload(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    return control->operations.fire_payload(&control->json, json_member(&control->json, params, "steps"));
}

static const char *inject_text(control_t *control, int token)
{
    const char *text = json_string(&control->json, token);
    if (text == NULL) {
        return "text must be a string";
    }
    return control->operations.type_text(text);
}

static const char *inject_keys(control_t *control, int token)
{
    if (control->json.tokens[token].type != JSMN_ARRAY || control->json.tokens[token].size == 0) {
        return "keys must be a list of key names";
    }
    control_status_t status;
    control->operations.get_status(&status);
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
    return control->operations.press_keys(&chord);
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
    return control->operations.move_mouse(&input);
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
    return control->operations.move_pointer(&input);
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
    image_as_t as = IMAGE_AS_AUTO;
    const char *wanted = string_param(control, params, "as");
    if (json_member(&control->json, params, "as") != JSON_NONE && (wanted == NULL || !image_as_parse(wanted, &as))) {
        return "as must be \"auto\", \"disk\" or \"disc\"";
    }
    return control->operations.set_msc_image(image, as);
}

static const char *list_images(control_t *control, int params, json_writer_t *result)
{
    uint32_t from = 0;
    int given = json_member(&control->json, params, "from");
    if (given != JSON_NONE && !json_size(&control->json, given, &from)) {
        return "from must be a whole number";
    }
    static control_image_t found[CONTROL_IMAGES];
    int count = 0;
    bool more = false;
    const char *error = control->operations.list_images(from, found, CONTROL_IMAGES, &count, &more);
    if (error != NULL) {
        return error;
    }
    json_write(result, "{\"images\":[");
    for (int i = 0; i < count; i++) {
        json_write(result, "%s{\"name\":", i > 0 ? "," : "");
        json_write_string(result, found[i].name);
        json_write(result, ",\"size\":%" PRIu64 ",\"disk\":%s}", found[i].size, found[i].starts_as_disk ? "true" : "false");
    }
    if (more) {
        json_write(result, "],\"next\":%" PRIu32 "}", from + (uint32_t)count);
    } else {
        json_write(result, "],\"next\":null}");
    }
    return NULL;
}

static bool boolean_param(const control_t *control, int params, const char *name, bool *present, bool *value)
{
    int token = json_member(&control->json, params, name);
    *present = token != JSON_NONE;
    if (!*present) {
        return true;
    }
    const jsmntok_t *found = &control->json.tokens[token];
    const char *text = control->json.text + found->start;
    size_t length = (size_t)(found->end - found->start);
    if (found->type != JSMN_PRIMITIVE || (length != 4 && length != 5)) {
        return false;
    }
    *value = length == 4 && strncmp(text, "true", 4) == 0;
    return *value || (length == 5 && strncmp(text, "false", 5) == 0);
}

static const char *set_network(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    control_network_change_t change = {0};
    if (!boolean_param(control, params, "enabled", &change.has_enabled, &change.enabled)) {
        return "enabled must be true or false";
    }
    if (!boolean_param(control, params, "dhcp", &change.has_dhcp, &change.dhcp)) {
        return "dhcp must be true or false";
    }
    int prefix = json_member(&control->json, params, "prefix");
    long bits;
    if (prefix != JSON_NONE) {
        if (!json_integer(&control->json, prefix, 8, 30, &bits)) {
            return "prefix must be a number from 8 to 30";
        }
        change.has_prefix = true;
        change.prefix = (int)bits;
    }
    int address = json_member(&control->json, params, "address");
    int dns = json_member(&control->json, params, "dns");
    change.address = string_param(control, params, "address");
    change.dns = string_param(control, params, "dns");
    if ((address != JSON_NONE && change.address == NULL) || (dns != JSON_NONE && change.dns == NULL)) {
        return "address and dns must be strings";
    }
    return control->operations.set_network(&change);
}

static const char *scan_wifi(control_t *control, int params, json_writer_t *result)
{
    (void)params;
    static control_wifi_t found[NETWORK_FOUND];
    int count = 0;
    const char *error = control->operations.scan_wifi(found, NETWORK_FOUND, &count);
    if (error != NULL) {
        return error;
    }
    json_write(result, "{\"networks\":[");
    for (int i = 0; i < count; i++) {
        json_write(result, i > 0 ? ",{\"ssid\":" : "{\"ssid\":");
        json_write_string(result, found[i].ssid);
        json_write(result, ",\"signal\":%d,\"secured\":%s,\"saved\":%s}", found[i].signal,
                   found[i].secured ? "true" : "false", found[i].saved ? "true" : "false");
    }
    json_write(result, "]}");
    return NULL;
}

static const char *network_name(control_t *control, int params, const char **ssid)
{
    *ssid = string_param(control, params, "ssid");
    if (*ssid == NULL || (*ssid)[0] == '\0' || strlen(*ssid) >= NETWORK_NAME_SIZE) {
        return "ssid must be a name of 1 to 32 bytes";
    }
    return NULL;
}

static const char *join_wifi(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *ssid;
    const char *error = network_name(control, params, &ssid);
    if (error != NULL) {
        return error;
    }
    const char *password = string_param(control, params, "password");
    if (json_member(&control->json, params, "password") != JSON_NONE &&
        (password == NULL || strlen(password) < 8 || strlen(password) > 63)) {
        return "a Wi-Fi password has 8 to 63 characters";
    }
    return control->operations.join_wifi(ssid, password);
}

static const char *forget_wifi(control_t *control, int params, json_writer_t *result)
{
    (void)result;
    const char *ssid;
    const char *error = network_name(control, params, &ssid);
    return error != NULL ? error : control->operations.forget_wifi(ssid);
}

static const struct {
    const char *method;
    handler_t handle;
} HANDLERS[] = {
    {"get_status", get_status},     {"set_mode", set_mode},     {"set_layout", set_layout},
    {"fire_payload", fire_payload}, {"inject_hid", inject_hid}, {"set_msc_image", set_msc_image},
    {"set_network", set_network},   {"scan_wifi", scan_wifi},   {"join_wifi", join_wifi},
    {"forget_wifi", forget_wifi},   {"list_images", list_images},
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
