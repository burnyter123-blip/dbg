#include "bootstrap.h"
#include "check.h"
#include "utf8.h"

#include <xkbcommon/xkbcommon-compose.h>
#include <xkbcommon/xkbcommon.h>

/* The key strokes of the layout files, read back by xkbcommon with the
 * keymaps that Linux desktops use. */

#define XKB_OFFSET 8

/* evdev key codes by HID usage, from hid_keyboard[] in Linux'
 * drivers/hid/hid-input.c. */
static const uint8_t EVDEV[] = {
    0,  0,  0,  0,  30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38, 50, 49, 24, 25, 16, 19, 31, 20, 22, 47, 17,
    45, 21, 44, 2,  3,  4,  5,  6,  7,  8,  9,  10, 11, 28, 1,  14, 15, 57, 12, 13, 26, 27, 43, 43, 39, 40, 41,
    51, 52, 53, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 87, 88, 99, 70, 119, 110, 102, 104, 111, 107, 109, 106,
    105, 108, 103, 69, 98, 55, 74, 78, 96, 79, 80, 81, 75, 76, 77, 71, 72, 73, 82, 83, 86, 127,
};

/* evdev key codes of the modifier bits, from the same table (usage 0xe0 on). */
static const uint8_t EVDEV_MODIFIERS[8] = {29, 42, 56, 125, 97, 54, 100, 126};

typedef struct {
    struct xkb_state *state;
    struct xkb_compose_state *compose;
    char text[256];
} pc_t;

static struct xkb_context *context;

static void change_modifiers(pc_t *pc, uint8_t modifiers, enum xkb_key_direction direction)
{
    for (int bit = 0; bit < 8; bit++) {
        if (modifiers & 1 << bit) {
            xkb_state_update_key(pc->state, EVDEV_MODIFIERS[bit] + XKB_OFFSET, direction);
        }
    }
}

static void press_key(pc_t *pc, keystroke_t stroke)
{
    CHECK(stroke.usage < sizeof(EVDEV) && EVDEV[stroke.usage] != 0);
    xkb_keycode_t key = EVDEV[stroke.usage] + XKB_OFFSET;
    size_t length = strlen(pc->text);
    change_modifiers(pc, stroke.modifiers, XKB_KEY_DOWN);
    xkb_keysym_t symbol = xkb_state_key_get_one_sym(pc->state, key);
    xkb_compose_state_feed(pc->compose, symbol);
    switch (xkb_compose_state_get_status(pc->compose)) {
    case XKB_COMPOSE_NOTHING:
        CHECK(xkb_state_key_get_utf8(pc->state, key, pc->text + length, sizeof(pc->text) - length) > 0);
        break;
    case XKB_COMPOSE_COMPOSED:
        xkb_compose_state_get_utf8(pc->compose, pc->text + length, sizeof(pc->text) - length);
        xkb_compose_state_reset(pc->compose);
        break;
    case XKB_COMPOSE_COMPOSING:
        break;
    case XKB_COMPOSE_CANCELLED:
        CHECK(!"the dead key was cancelled");
    }
    change_modifiers(pc, stroke.modifiers, XKB_KEY_UP);
}

static void new_pc(pc_t *pc, const char *layout)
{
    struct xkb_rule_names names = {.rules = "evdev", .model = "pc105", .layout = layout};
    struct xkb_keymap *keymap = xkb_keymap_new_from_names(context, &names, XKB_KEYMAP_COMPILE_NO_FLAGS);
    CHECK(keymap != NULL);
    pc->state = xkb_state_new(keymap);
    xkb_keymap_unref(keymap);
    struct xkb_compose_table *table =
        xkb_compose_table_new_from_locale(context, "de_DE.UTF-8", XKB_COMPOSE_COMPILE_NO_FLAGS);
    CHECK(table != NULL);
    pc->compose = xkb_compose_state_new(table, XKB_COMPOSE_STATE_NO_FLAGS);
    xkb_compose_table_unref(table);
    pc->text[0] = '\0';
}

static void free_pc(pc_t *pc)
{
    xkb_state_unref(pc->state);
    xkb_compose_state_unref(pc->compose);
}

/* Every character up to U+FFFF that the layout file has must come out as
 * itself. Returns how many there are. */
static int check_all_characters(keyboard_layout_t layout, const char *xkb_layout)
{
    int found = 0;
    for (uint32_t character = 1; character <= 0xffff; character++) {
        keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
        size_t count;
        if (bootstrap_character(character, layout, strokes, &count) != NULL) {
            continue;
        }
        found++;
        pc_t pc;
        new_pc(&pc, xkb_layout);
        for (size_t i = 0; i < count; i++) {
            press_key(&pc, strokes[i]);
        }
        const char *text = pc.text;
        uint32_t typed;
        CHECK(*text != '\0' && utf8_next(&text, &typed) && *text == '\0');
        /* The Enter key sends a carriage return. */
        if (typed != (character == '\n' ? '\r' : character)) {
            fprintf(stderr, "U+%04X came out as U+%04X\n", (unsigned)character, (unsigned)typed);
            exit(1);
        }
        free_pc(&pc);
    }
    return found;
}

static void check_has(keyboard_layout_t layout, const char *text)
{
    while (*text != '\0') {
        uint32_t character;
        keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
        size_t count;
        CHECK(utf8_next(&text, &character));
        const char *error = bootstrap_character(character, layout, strokes, &count);
        CHECK_TEXT(error != NULL ? error : "", "");
    }
}

static void check_has_ascii(keyboard_layout_t layout)
{
    for (char character = ' '; character <= '~'; character++) {
        check_has(layout, (const char[]){character, '\0'});
    }
    check_has(layout, "\n\t");
}

static void test_german(void)
{
    check_has_ascii(LAYOUT_DE);
    check_has(LAYOUT_DE, "äöüÄÖÜß€§°²³µ");
    CHECK(check_all_characters(LAYOUT_DE, "de") == 97 + 13);
}

static void test_us(void)
{
    check_has_ascii(LAYOUT_US);
    CHECK(check_all_characters(LAYOUT_US, "us") == 97);
}

static pc_t replay_pc;

static const char *replay_press(keystroke_t stroke)
{
    /* The chord that opens the run dialog and Enter are not text. */
    if (stroke.usage != 0x28 && !(stroke.modifiers & (KEY_MODIFIER_ALT | KEY_MODIFIER_GUI))) {
        press_key(&replay_pc, stroke);
    }
    return NULL;
}

static const char *replay_wait(uint32_t milliseconds)
{
    (void)milliseconds;
    return NULL;
}

static void replay(const char *payload, keyboard_layout_t layout, const char *name)
{
    static const bootstrap_keyboard_t keyboard = {.press = replay_press, .wait = replay_wait};
    static json_t json;
    char copy[2048];
    strcpy(copy, payload);
    CHECK(json_parse(&json, copy, strlen(copy)));
    new_pc(&replay_pc, name);
    CHECK(bootstrap_fire(&json, json_member(&json, 0, "steps"), layout, &keyboard) == NULL);
}

/* What the PC receives for the payloads of the app, on both layouts. */
static void test_payloads(void)
{
    static const char *const NAMES[] = {"linux-run", "linux-run-admin", "windows-run", "windows-run-admin"};
    for (size_t i = 0; i < sizeof(NAMES) / sizeof(NAMES[0]); i++) {
        char payload[2048];
        char german[256];
        snprintf(payload, sizeof(payload), "%s/%s.json", PAYLOADS, NAMES[i]);
        FILE *file = fopen(payload, "r");
        CHECK(file != NULL);
        payload[fread(payload, 1, sizeof(payload) - 1, file)] = '\0';
        fclose(file);
        replay(payload, LAYOUT_DE, "de");
        strcpy(german, replay_pc.text);
        free_pc(&replay_pc);
        replay(payload, LAYOUT_US, "us");
        CHECK_TEXT(replay_pc.text, german);
        free_pc(&replay_pc);
        printf("%s (%zu): %s\n", NAMES[i], strlen(german), german);
    }
}

int main(void)
{
    context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    bootstrap_init(CARD);
    RUN(test_german);
    RUN(test_us);
    RUN(test_payloads);
    xkb_context_unref(context);
}
