#include "check.h"
#include "control.h"

static char calls[512];
static size_t payload_count;
static const char *failure;
static keyboard_layout_t current_layout = LAYOUT_DE;

static void record(const char *text)
{
    strncat(calls, text, sizeof(calls) - strlen(calls) - 1);
}

static void get_status(void *context, control_status_t *status)
{
    (void)context;
    *status = (control_status_t){.os = OS_LINUX,
                                 .layout = current_layout,
                                 .agent_connected = true,
                                 .sd_present = false,
                                 .msc_image = "agent",
                                 .firmware = "0.1.0"};
}

static size_t list_payloads(void *context, payload_info_t *payloads, size_t capacity)
{
    (void)context;
    CHECK(payload_count <= capacity);
    for (size_t i = 0; i < payload_count; i++) {
        memset(&payloads[i], 0, sizeof(payloads[i]));
        memset(payloads[i].name, '\x01', PAYLOAD_NAME_SIZE - 1);
        payloads[i].os = OS_WINDOWS;
    }
    if (payload_count == 1) {
        strcpy(payloads[0].id, "win-run");
        strcpy(payloads[0].name, "Win+R \"run\"");
    }
    return payload_count;
}

static void set_mode(void *context, os_mode_t os)
{
    (void)context;
    record("mode ");
    record(os_name(os));
}

static void set_layout(void *context, keyboard_layout_t layout)
{
    (void)context;
    record("layout ");
    record(layout_name(layout));
}

static const char *fire_payload(void *context, const char *id)
{
    (void)context;
    record("fire ");
    record(id);
    return failure;
}

static const char *type_text(void *context, const char *text)
{
    (void)context;
    record("type ");
    record(text);
    return failure;
}

static const char *press_keys(void *context, const key_chord_t *chord)
{
    (void)context;
    char text[64];
    snprintf(text, sizeof(text), "keys %02x %02x %02x %02x", chord->modifiers, chord->usages[0], chord->usages[1],
             chord->usages[2]);
    record(text);
    return failure;
}

static const char *move_mouse(void *context, const mouse_input_t *input)
{
    (void)context;
    char text[64];
    snprintf(text, sizeof(text), "mouse %d %d %d %d", input->dx, input->dy, input->wheel, input->buttons);
    record(text);
    return failure;
}

static const char *move_pointer(void *context, const pointer_input_t *input)
{
    (void)context;
    char text[64];
    snprintf(text, sizeof(text), "pointer %u %u %d %d", input->x, input->y, input->wheel, input->buttons);
    record(text);
    return failure;
}

static const char *set_msc_image(void *context, const char *name)
{
    (void)context;
    record("image ");
    record(name);
    return failure;
}

static control_t control = {
    .operations = {.get_status = get_status,
                   .list_payloads = list_payloads,
                   .set_mode = set_mode,
                   .set_layout = set_layout,
                   .fire_payload = fire_payload,
                   .type_text = type_text,
                   .press_keys = press_keys,
                   .move_mouse = move_mouse,
                   .move_pointer = move_pointer,
                   .set_msc_image = set_msc_image},
};

static void expect(const char *request, const char *expected_calls, const char *expected_reply)
{
    static char reply[4097];
    char *copy = strdup(request);
    calls[0] = '\0';
    size_t length = control_handle(&control, copy, strlen(copy), reply, sizeof(reply));
    CHECK(length == strlen(reply));
    CHECK_TEXT(calls, expected_calls);
    CHECK_TEXT(reply, expected_reply);
    free(copy);
}

static void test_requests(void)
{
    expect("{\"id\":1,\"method\":\"get_status\"}", "",
           "{\"id\":1,\"result\":{\"os\":\"linux\",\"layout\":\"de\",\"agent_connected\":true,"
           "\"msc_image\":\"agent\",\"firmware\":\"0.1.0\",\"sd_present\":false}}");
    expect("{\"params\":{\"os\":\"windows\"},\"method\":\"set_mode\",\"id\":2}", "mode windows", "{\"id\":2,\"result\":{}}");
    expect("{\"id\":3,\"method\":\"set_layout\",\"params\":{\"layout\":\"us\"}}", "layout us", "{\"id\":3,\"result\":{}}");
    expect("{\"id\":4,\"method\":\"fire_payload\",\"params\":{\"id\":\"win-run\"}}", "fire win-run",
           "{\"id\":4,\"result\":{}}");
    expect("{\"id\":5,\"method\":\"set_msc_image\",\"params\":{\"image\":\"none\"}}", "image none",
           "{\"id\":5,\"result\":{}}");
}

static void test_list_payloads(void)
{
    payload_count = 0;
    expect("{\"id\":1,\"method\":\"list_payloads\"}", "", "{\"id\":1,\"result\":{\"payloads\":[]}}");
    payload_count = 1;
    expect("{\"id\":1,\"method\":\"list_payloads\",\"params\":{}}", "",
           "{\"id\":1,\"result\":{\"payloads\":[{\"id\":\"win-run\",\"name\":\"Win+R \\\"run\\\"\",\"os\":\"windows\"}]}}");
    payload_count = CONTROL_MAX_PAYLOADS;
    expect("{\"id\":1,\"method\":\"list_payloads\"}", "", "{\"id\":1,\"error\":\"the reply is too long\"}");
}

static void test_inject_text(void)
{
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"text\":\"a\\\"\\u00e4\\ud83d\\ude00\\n{\"}}",
           "type a\"ä😀\n{", "{\"id\":1,\"result\":{}}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"text\":\"a\\u0000b\"}}", "",
           "{\"id\":1,\"error\":\"text must be a string\"}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"text\":\"\\ud83d\"}}", "",
           "{\"id\":1,\"error\":\"text must be a string\"}");
}

static void test_inject_keys(void)
{
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"ctrl\",\"alt\",\"delete\"]}}", "keys 05 4c 00 00",
           "{\"id\":1,\"result\":{}}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"z\",\"f12\",\"0\"]}}", "keys 00 1c 45 27",
           "{\"id\":1,\"result\":{}}");
    current_layout = LAYOUT_US;
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"z\"]}}", "keys 00 1d 00 00",
           "{\"id\":1,\"result\":{}}");
    current_layout = LAYOUT_DE;
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"nope\"]}}", "",
           "{\"id\":1,\"error\":\"unknown key name\"}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[]}}", "",
           "{\"id\":1,\"error\":\"keys must be a list of key names\"}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"a\",\"b\",\"c\",\"d\",\"e\",\"f\",\"g\"]}}", "",
           "{\"id\":1,\"error\":\"too many keys in one chord\"}");
}

static void test_inject_mouse(void)
{
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":{\"dx\":-300,\"dy\":4,\"wheel\":-1,\"buttons\":5}}}",
           "mouse -300 4 -1 5", "{\"id\":1,\"result\":{}}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":{\"buttons\":1}}}", "mouse 0 0 0 1",
           "{\"id\":1,\"result\":{}}");
    const char *error = "{\"id\":1,\"error\":\"mouse needs integers: dx, dy (up to 32767), wheel (up to 127), buttons "
                        "(0 to 7)\"}";
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":{\"dx\":1.5}}}", "", error);
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":{\"dx\":40000}}}", "", error);
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":7}}", "", error);
}

static void test_inject_pointer(void)
{
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"pointer\":{\"x\":32767,\"y\":0,\"wheel\":-127,\"buttons\":7}}}",
           "pointer 32767 0 -127 7", "{\"id\":1,\"result\":{}}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"pointer\":{\"x\":0,\"y\":32767}}}", "pointer 0 32767 0 0",
           "{\"id\":1,\"result\":{}}");
    const char *invalid[] = {
        "{}", "{\"x\":1}", "{\"y\":1}", "{\"x\":-1,\"y\":1}", "{\"x\":1,\"y\":32768}", "{\"x\":1.5,\"y\":1}",
        "{\"x\":\"1\",\"y\":1}", "{\"x\":1,\"y\":1,\"buttons\":8}", "{\"x\":1,\"y\":1,\"wheel\":128}", "[1,1]", "7",
    };
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        char request[160];
        snprintf(request, sizeof(request), "{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"pointer\":%s}}", invalid[i]);
        expect(request, "",
               "{\"id\":1,\"error\":\"pointer needs integers: x, y (both required, 0 to 32767), wheel (up to 127), buttons "
               "(0 to 7)\"}");
    }
}

static void test_errors(void)
{
    const char *not_json = "{\"id\":null,\"error\":\"not a JSON object, or too many elements\"}";
    expect("{", "", not_json);
    expect("[1]", "", not_json);
    expect("{} x", "", not_json);
    char deep[4097];
    memset(deep, '[', sizeof(deep) - 1);
    deep[sizeof(deep) - 1] = '\0';
    expect(deep, "", not_json);
    expect("{\"method\":\"get_status\"}", "", "{\"id\":null,\"error\":\"id must be a non-negative integer\"}");
    expect("{\"id\":\"7\",\"method\":\"get_status\"}", "", "{\"id\":null,\"error\":\"id must be a non-negative integer\"}");
    expect("{\"id\":1}", "", "{\"id\":1,\"error\":\"method must be a string\"}");
    expect("{\"id\":1,\"method\":\"reboot\"}", "", "{\"id\":1,\"error\":\"unknown method\"}");
    expect("{\"id\":1,\"method\":\"set_mode\"}", "", "{\"id\":1,\"error\":\"os must be \\\"windows\\\" or \\\"linux\\\"\"}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{}}", "",
           "{\"id\":1,\"error\":\"give exactly one of text, keys, mouse, pointer\"}");
    expect("{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"mouse\":{\"dx\":1},\"pointer\":{\"x\":1,\"y\":1}}}", "",
           "{\"id\":1,\"error\":\"give exactly one of text, keys, mouse, pointer\"}");
    failure = "the app disconnected";
    expect("{\"id\":1,\"method\":\"fire_payload\",\"params\":{\"id\":\"x\"}}", "fire x",
           "{\"id\":1,\"error\":\"the app disconnected\"}");
    failure = NULL;
}

/* Random damage to valid requests must never break the parser. */
static void test_damaged_requests(void)
{
    const char *request = "{\"id\":1,\"method\":\"inject_hid\",\"params\":{\"keys\":[\"ctrl\",\"\\u00e4\"],\"mouse\":{\"dx\":1}}}";
    size_t length = strlen(request);
    static char reply[4097];
    srand(1);
    for (int i = 0; i < 200000; i++) {
        size_t size = 1 + (size_t)rand() % length;
        char *copy = malloc(size);
        memcpy(copy, request, size);
        for (int j = rand() % 4; j > 0; j--) {
            const char characters[] = "{}[]\",:\\u01dx \0\xff";
            copy[(size_t)rand() % size] = characters[(size_t)rand() % (sizeof(characters) - 1)];
        }
        calls[0] = '\0';
        size_t reply_length = control_handle(&control, copy, size, reply, sizeof(reply));
        CHECK(reply_length > 0 && reply[0] == '{' && reply[reply_length - 1] == '}');
        free(copy);
    }
}

int main(void)
{
    RUN(test_requests);
    RUN(test_list_payloads);
    RUN(test_inject_text);
    RUN(test_inject_keys);
    RUN(test_inject_mouse);
    RUN(test_inject_pointer);
    RUN(test_errors);
    RUN(test_damaged_requests);
}
