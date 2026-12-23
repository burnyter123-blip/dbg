#include "bootstrap.h"
#include "check.h"

#include <sys/stat.h>
#include <unistd.h>

#define NEVER 1000

static char typed[8192];
static int presses, presses_before_failure = NEVER;
static int waits, waits_before_failure = NEVER;
static char card[] = "/tmp/rdbg-card-XXXXXX";

static const char *press(keystroke_t stroke)
{
    size_t length = strlen(typed);
    snprintf(typed + length, sizeof(typed) - length, "%02x:%02x ", stroke.modifiers, stroke.usage);
    return presses++ == presses_before_failure ? "press failed" : NULL;
}

static const char *wait_for(uint32_t milliseconds)
{
    size_t length = strlen(typed);
    snprintf(typed + length, sizeof(typed) - length, "%ums ", (unsigned)milliseconds);
    return waits++ == waits_before_failure ? "wait failed" : NULL;
}

static const char *fire(const char *id, os_mode_t os, keyboard_layout_t layout)
{
    static const bootstrap_keyboard_t keyboard = {.press = press, .wait = wait_for};
    typed[0] = '\0';
    presses = waits = 0;
    const char *error = bootstrap_fire(id, os, layout, &keyboard);
    return error != NULL ? error : "ok";
}

static void write_file(const char *name, const char *content)
{
    char path[128];
    snprintf(path, sizeof(path), "%s/%s", card, name);
    FILE *file = fopen(path, "w");
    CHECK(file != NULL && fputs(content, file) >= 0 && fclose(file) == 0);
}

static void remove_file(const char *name)
{
    char path[128];
    snprintf(path, sizeof(path), "%s/%s", card, name);
    CHECK(remove(path) == 0);
}

static void create_card(void)
{
    char path[128];
    CHECK(mkdtemp(card) != NULL);
    snprintf(path, sizeof(path), "%s/layouts", card);
    CHECK(mkdir(path, 0700) == 0);
    snprintf(path, sizeof(path), "%s/payloads", card);
    CHECK(mkdir(path, 0700) == 0);
    write_file("layouts/de.txt", "// test\r\na 04\r\n@ altgr+14\r\n^ 35 2c\r\nZ shift+1c");
    write_file("layouts/us.txt", "a 04\n");
}

static const char *fire_steps(const char *steps)
{
    static char payload[4096];
    snprintf(payload, sizeof(payload), "{\"name\":\"Test\",\"os\":\"linux\",\"steps\":%s}", steps);
    write_file("payloads/test.json", payload);
    return fire("test", OS_LINUX, LAYOUT_DE);
}

static void test_fire(void)
{
    CHECK_TEXT(fire_steps("[{\"keys\":[\"alt\",\"f2\"]},{\"delay\":500},{\"text\":\"a @^Z\"},{\"keys\":[\"enter\"]}]"),
               "ok");
    CHECK_TEXT(typed, "04:3b 500ms 00:04 00:2c 40:14 00:35 00:2c 02:1c 00:28 ");
    /* Letters in chords follow the layout. */
    CHECK_TEXT(fire_steps("[{\"keys\":[\"ctrl\",\"z\"]}]"), "ok");
    CHECK_TEXT(typed, "01:1c ");
}

static void test_stops_at_failure(void)
{
    const char *steps = "[{\"text\":\"aa\"},{\"delay\":1},{\"text\":\"a\"}]";
    presses_before_failure = 1;
    CHECK_TEXT(fire_steps(steps), "press failed");
    CHECK_TEXT(typed, "00:04 00:04 ");
    presses_before_failure = NEVER;
    waits_before_failure = 0;
    CHECK_TEXT(fire_steps(steps), "wait failed");
    CHECK_TEXT(typed, "00:04 00:04 1ms ");
    waits_before_failure = NEVER;
}

/* Everything here is found before the first key is pressed. */
static void test_refused(void)
{
    static const struct {
        const char *steps;
        const char *error;
    } CASES[] = {
        {"[{\"text\":\"a\"},{\"text\":\"ab\"}]", "payload: the de keyboard layout has no character U+0062"},
        {"[{\"text\":\"a\"},{\"text\":\"€\"}]", "payload: the de keyboard layout has no character U+20AC"},
        {"[{\"text\":\"a\\n\"}]", "payload: text must not contain control characters"},
        {"[{\"text\":\"a\\u0000\"}]", "payload: text must be a string"},
        {"[{\"text\":\"a\xff\"}]", "payload: text is not valid UTF-8"},
        {"[{\"text\":\"a\"},{\"text\":5}]", "payload: text must be a string"},
        {"[{\"text\":\"a\"},{\"delay\":10001}]", "payload: delay must be 0 to 10000 milliseconds"},
        {"[{\"text\":\"a\"},{\"delay\":-1}]", "payload: delay must be 0 to 10000 milliseconds"},
        {"[{\"text\":\"a\"},{\"keys\":[]}]", "payload: keys must be a list of key names"},
        {"[{\"text\":\"a\"},{\"keys\":\"enter\"}]", "payload: keys must be a list of key names"},
        {"[{\"text\":\"a\"},{\"keys\":[\"hyper\"]}]", "payload: unknown key name"},
        {"[{\"text\":\"a\"},{\"keys\":[\"alt\"]}]",
         "payload: keys must have exactly one key besides ctrl, shift, alt, win"},
        {"[{\"text\":\"a\"},{\"keys\":[\"a\",\"f1\"]}]",
         "payload: keys must have exactly one key besides ctrl, shift, alt, win"},
        {"[{\"text\":\"a\"},{\"keys\":[\"enter\"]},{\"delay\":1}]", "payload: enter must be the last step"},
        {"[{\"keys\":[\"ctrl\",\"enter\"]},{\"keys\":[\"enter\"]}]", "payload: enter must be the last step"},
        {"[{\"text\":\"a\"},{\"click\":1}]", "payload: every step needs exactly one of keys, text, delay"},
        {"[{\"text\":\"a\",\"delay\":1}]", "payload: every step needs exactly one of keys, text, delay"},
        {"[{\"text\":\"a\"},7]", "payload: every step needs exactly one of keys, text, delay"},
        {"[{}]", "payload: every step needs exactly one of keys, text, delay"},
        {"[]", "payload: it needs 1 to 16 steps"},
        {"{}", "payload: it needs exactly name, os and steps"},
        {"[{\"text\":\"a\"}],\"extra\":1", "payload: it needs exactly name, os and steps"},
        {"[{\"text\":\"a\"}", "payload: not a JSON object, or too many elements"},
        {"[{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},"
         "{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},{\"delay\":1},"
         "{\"delay\":1},{\"delay\":1},{\"delay\":1}]",
         "payload: it needs 1 to 16 steps"},
    };
    for (size_t i = 0; i < sizeof(CASES) / sizeof(CASES[0]); i++) {
        CHECK_TEXT(fire_steps(CASES[i].steps), CASES[i].error);
        CHECK_TEXT(typed, "");
    }
    static char long_text[2048];
    memset(long_text, ' ', sizeof(long_text) - 1);
    CHECK_TEXT(fire_steps(long_text), "payload: the file is too long");
}

static void test_id_and_mode(void)
{
    CHECK_TEXT(fire_steps("[{\"text\":\"a\"}]"), "ok");
    CHECK_TEXT(fire("test", OS_WINDOWS, LAYOUT_DE), "this payload is for Linux, but the device is set to Windows");
    CHECK_TEXT(typed, "");
    CHECK_TEXT(fire("other", OS_LINUX, LAYOUT_DE), "payload: it is not on the SD card");
    const char *invalid = "payload ids have up to 31 lower case letters, digits and -";
    CHECK_TEXT(fire("", OS_LINUX, LAYOUT_DE), invalid);
    CHECK_TEXT(fire("../payloads/test", OS_LINUX, LAYOUT_DE), invalid);
    CHECK_TEXT(fire("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", OS_LINUX, LAYOUT_DE), invalid);
}

static void test_list(void)
{
    static payload_info_t payloads[CONTROL_MAX_PAYLOADS];
    write_file("payloads/a-first.json", "{\"name\":\"Fïrst\",\"os\":\"windows\",\"steps\":[{\"delay\":1}]}");
    write_file("payloads/broken.json", "{\"name\":\"Broken\"");
    write_file("payloads/no-os.json", "{\"name\":\"x\",\"os\":\"bsd\",\"steps\":[{\"delay\":1}]}");
    write_file("payloads/UPPER.json", "{\"name\":\"x\",\"os\":\"linux\",\"steps\":[{\"delay\":1}]}");
    write_file("payloads/notes.txt", "");
    CHECK(bootstrap_list(payloads, CONTROL_MAX_PAYLOADS) == 2);
    CHECK_TEXT(payloads[0].id, "a-first");
    CHECK_TEXT(payloads[0].name, "Fïrst");
    CHECK(payloads[0].os == OS_WINDOWS);
    CHECK_TEXT(payloads[1].id, "test");
    CHECK(payloads[1].os == OS_LINUX);
    CHECK(bootstrap_list(payloads, 1) == 1);
}

static const char *character_error(uint32_t character, keyboard_layout_t layout)
{
    keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
    size_t count;
    const char *error = bootstrap_character(character, layout, strokes, &count);
    return error != NULL ? error : "ok";
}

static void test_layout_files(void)
{
    static const struct {
        const char *file;
        const char *error;
    } CASES[] = {
        {"a 04\nb", "keyboard layout de, line 2: wrong format"},
        {"a 4", "keyboard layout de, line 1: wrong format"},
        {"a 04 ", "keyboard layout de, line 1: wrong format"},
        {"a  04", "keyboard layout de, line 1: wrong format"},
        {"ab 04", "keyboard layout de, line 1: wrong format"},
        {"a ctrl+04", "keyboard layout de, line 1: wrong format"},
        {"a 04 05 06", "keyboard layout de, line 1: wrong format"},
        {"a 28", "keyboard layout de, line 1: wrong format"},
        {"\xff 04", "keyboard layout de, line 1: wrong format"},
        {"a 04\n\na 05", "keyboard layout de, line 3: the character is listed twice"},
    };
    for (size_t i = 0; i < sizeof(CASES) / sizeof(CASES[0]); i++) {
        write_file("layouts/de.txt", CASES[i].file);
        bootstrap_init(card);
        CHECK_TEXT(character_error('a', LAYOUT_DE), CASES[i].error);
        /* A damaged table is not used in part. */
        CHECK_TEXT(character_error('a', LAYOUT_DE), CASES[i].error);
        CHECK_TEXT(character_error('a', LAYOUT_US), "ok");
    }
    remove_file("layouts/de.txt");
    bootstrap_init(card);
    CHECK_TEXT(character_error('a', LAYOUT_DE), "keyboard layout de: it is not on the SD card");
}

static void test_damaged_payloads(void)
{
    const char *valid = "{\"name\":\"T\\u00e4\",\"os\":\"linux\",\"steps\":[{\"keys\":[\"alt\",\"f2\"]},{\"text\":\"a\"}]}";
    char copy[128];
    srand(1);
    for (int i = 0; i < 20000; i++) {
        strcpy(copy, valid);
        for (int j = 1 + rand() % 4; j > 0; j--) {
            const char characters[] = "{}[]\",:\\u01dx \xff";
            copy[(size_t)rand() % strlen(valid)] = characters[(size_t)rand() % (sizeof(characters) - 1)];
        }
        copy[1 + (size_t)rand() % strlen(valid)] = '\0';
        write_file("payloads/test.json", rand() % 2 ? copy : valid);
        if (strcmp(fire("test", OS_LINUX, LAYOUT_US), "ok") != 0) {
            CHECK_TEXT(typed, "");
        }
    }
}

static void test_no_card(void)
{
    static payload_info_t payloads[1];
    bootstrap_init(NULL);
    CHECK(bootstrap_list(payloads, 1) == 0);
    CHECK_TEXT(fire("test", OS_LINUX, LAYOUT_DE), "there is no SD card with payloads");
    CHECK_TEXT(character_error('a', LAYOUT_DE), "there is no SD card with keyboard layouts");
}

static void remove_card(void)
{
    static const char *const NAMES[] = {
        "payloads/test.json",  "payloads/a-first.json", "payloads/broken.json", "payloads/no-os.json",
        "payloads/UPPER.json", "payloads/notes.txt",    "layouts/us.txt",       "payloads",
        "layouts",             "",
    };
    for (size_t i = 0; i < sizeof(NAMES) / sizeof(NAMES[0]); i++) {
        remove_file(NAMES[i]);
    }
}

/* Prints the reports of a payload on the card: test_bootstrap ID OS LAYOUT */
static int print_payload(char **arguments)
{
    os_mode_t os = strcmp(arguments[1], "windows") == 0 ? OS_WINDOWS : OS_LINUX;
    keyboard_layout_t layout = strcmp(arguments[2], "de") == 0 ? LAYOUT_DE : LAYOUT_US;
    bootstrap_init(CARD);
    const char *result = fire(arguments[0], os, layout);
    puts(strcmp(result, "ok") == 0 ? typed : result);
    return strcmp(result, "ok") != 0;
}

int main(int count, char **arguments)
{
    if (count == 4) {
        return print_payload(arguments + 1);
    }
    create_card();
    bootstrap_init(card);
    RUN(test_fire);
    RUN(test_stops_at_failure);
    RUN(test_refused);
    RUN(test_id_and_mode);
    RUN(test_list);
    RUN(test_damaged_payloads);
    RUN(test_layout_files);
    RUN(test_no_card);
    remove_card();
}
