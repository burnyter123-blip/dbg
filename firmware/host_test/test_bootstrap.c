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

static const char *fire(const char *request, keyboard_layout_t layout)
{
    static const bootstrap_keyboard_t keyboard = {.press = press, .wait = wait_for};
    static char copy[4097];
    static json_t json;
    CHECK(strlen(request) < sizeof(copy));
    strcpy(copy, request);
    typed[0] = '\0';
    presses = waits = 0;
    if (!json_parse(&json, copy, strlen(copy))) {
        return "not JSON";
    }
    const char *error = bootstrap_fire(&json, json_member(&json, 0, "steps"), layout, &keyboard);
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
    write_file("layouts/de.txt", "// test\r\na 04\r\n@ altgr+14\r\n^ 35 2c\r\nZ shift+1c");
    write_file("layouts/us.txt", "a 04\n");
}

static const char *fire_steps(const char *steps)
{
    static char request[4096];
    snprintf(request, sizeof(request), "{\"steps\":%s}", steps);
    return fire(request, LAYOUT_DE);
}

static void test_fire(void)
{
    CHECK_TEXT(fire_steps("[{\"keys\":[\"alt\",\"f2\"]},{\"delay\":500},{\"text\":\"a @^Z\"},{\"keys\":[\"enter\"]}]"),
               "ok");
    CHECK_TEXT(typed, "04:3b 500ms 00:04 00:2c 40:14 00:35 00:2c 02:1c 00:28 ");
    /* Letters in chords follow the layout. */
    CHECK_TEXT(fire_steps("[{\"keys\":[\"ctrl\",\"z\"]}]"), "ok");
    CHECK_TEXT(typed, "01:1c ");
    /* Win alone opens the start menu, and commands can follow each other. */
    CHECK_TEXT(fire_steps("[{\"keys\":[\"win\"]},{\"text\":\"a\"},{\"keys\":[\"enter\"]},{\"text\":\"a\"}]"), "ok");
    CHECK_TEXT(typed, "08:00 00:04 00:28 00:04 ");
    CHECK_TEXT(fire_steps("[{\"text\":\"a\"},{\"keys\":[\"ctrl\",\"shift\",\"enter\"]}]"), "ok");
    CHECK_TEXT(typed, "00:04 03:28 ");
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
        {"[{\"text\":\"a\"},{\"text\":\"ab\"}]", "the de keyboard layout has no character U+0062"},
        {"[{\"text\":\"a\"},{\"text\":\"€\"}]", "the de keyboard layout has no character U+20AC"},
        {"[{\"text\":\"a\\n\"}]", "text must not contain control characters"},
        {"[{\"text\":\"a\\u0000\"}]", "text must be a string"},
        {"[{\"text\":\"a\xff\"}]", "text is not valid UTF-8"},
        {"[{\"text\":\"a\"},{\"text\":5}]", "text must be a string"},
        {"[{\"text\":\"a\"},{\"delay\":10001}]", "delay must be 0 to 10000 milliseconds"},
        {"[{\"text\":\"a\"},{\"delay\":-1}]", "delay must be 0 to 10000 milliseconds"},
        {"[{\"text\":\"a\"},{\"keys\":[]}]", "keys must be a list of key names"},
        {"[{\"text\":\"a\"},{\"keys\":\"enter\"}]", "keys must be a list of key names"},
        {"[{\"text\":\"a\"},{\"keys\":[\"hyper\"]}]", "unknown key name"},
        {"[{\"text\":\"a\"},{\"keys\":[\"a\",\"f1\"]}]",
         "keys must have at most one key besides ctrl, shift, alt, win"},
        {"[{\"keys\":[\"ctrl\",\"shift\",\"enter\"]},{\"keys\":[\"alt\",\"y\"]}]",
         "ctrl+shift+enter must be the last step: the person at the PC answers the prompt"},
        {"[{\"text\":\"a\"},{\"click\":1}]", "every step needs exactly one of keys, text, delay"},
        {"[{\"text\":\"a\",\"delay\":1}]", "every step needs exactly one of keys, text, delay"},
        {"[{\"text\":\"a\"},7]", "every step needs exactly one of keys, text, delay"},
        {"[{}]", "every step needs exactly one of keys, text, delay"},
        {"[]", "steps must be a list of 1 to 32 steps"},
        {"{}", "steps must be a list of 1 to 32 steps"},
        {"[{\"text\":\"a\"}", "not JSON"},
    };
    for (size_t i = 0; i < sizeof(CASES) / sizeof(CASES[0]); i++) {
        CHECK_TEXT(fire_steps(CASES[i].steps), CASES[i].error);
        CHECK_TEXT(typed, "");
    }
    CHECK_TEXT(fire("{}", LAYOUT_DE), "steps must be a list of 1 to 32 steps");
}

static void test_longest(void)
{
    char steps[1024] = "[";
    for (int i = 0; i < BOOTSTRAP_MAX_STEPS; i++) {
        strcat(steps, i == 0 ? "{\"keys\":[\"shift\",\"a\"]}" : ",{\"keys\":[\"shift\",\"a\"]}");
    }
    char one_more[1100];
    snprintf(one_more, sizeof(one_more), "%s,{\"delay\":1}]", steps);
    strcat(steps, "]");
    CHECK_TEXT(fire_steps(steps), "ok");
    CHECK(presses == BOOTSTRAP_MAX_STEPS);
    CHECK_TEXT(fire_steps(one_more), "steps must be a list of 1 to 32 steps");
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
    const char *valid = "{\"name\":\"T\\u00e4\",\"steps\":[{\"keys\":[\"alt\",\"f2\"]},{\"text\":\"a\"}]}";
    char copy[128];
    srand(1);
    for (int i = 0; i < 20000; i++) {
        strcpy(copy, valid);
        for (int j = 1 + rand() % 4; j > 0; j--) {
            const char characters[] = "{}[]\",:\\u01dx \xff";
            copy[(size_t)rand() % strlen(valid)] = characters[(size_t)rand() % (sizeof(characters) - 1)];
        }
        copy[1 + (size_t)rand() % strlen(valid)] = '\0';
        if (strcmp(fire(copy, LAYOUT_US), "ok") != 0) {
            CHECK_TEXT(typed, "");
        }
    }
}

static void test_no_card(void)
{
    bootstrap_init(NULL);
    CHECK_TEXT(character_error('a', LAYOUT_DE), "there is no SD card with keyboard layouts");
}

static void remove_card(void)
{
    static const char *const NAMES[] = {"layouts/us.txt", "layouts", ""};
    for (size_t i = 0; i < sizeof(NAMES) / sizeof(NAMES[0]); i++) {
        remove_file(NAMES[i]);
    }
}

/* Prints the reports of a payload for the card's layouts: test_bootstrap FILE LAYOUT */
static int print_payload(char **arguments)
{
    static char request[4097];
    FILE *file = fopen(arguments[0], "r");
    CHECK(file != NULL);
    request[fread(request, 1, sizeof(request) - 1, file)] = '\0';
    fclose(file);
    bootstrap_init(CARD);
    const char *result = fire(request, strcmp(arguments[1], "de") == 0 ? LAYOUT_DE : LAYOUT_US);
    puts(strcmp(result, "ok") == 0 ? typed : result);
    return strcmp(result, "ok") != 0;
}

int main(int count, char **arguments)
{
    if (count == 3) {
        return print_payload(arguments + 1);
    }
    create_card();
    bootstrap_init(card);
    RUN(test_fire);
    RUN(test_stops_at_failure);
    RUN(test_refused);
    RUN(test_longest);
    RUN(test_damaged_payloads);
    RUN(test_layout_files);
    RUN(test_no_card);
    remove_card();
}
