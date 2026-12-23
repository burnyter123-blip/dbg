#include "layout.h"

#include "sd_file.h"
#include "utf8.h"
#include <stdio.h>
#include <string.h>

#define FILE_SIZE 3072
#define MAX_ENTRIES 160
#define MODIFIER_ALTGR 0x40

typedef struct {
    uint32_t character;
    keystroke_t strokes[BOOTSTRAP_MAX_STROKES];
} entry_t;

/* The same on every layout. */
static const entry_t COMMON[] = {
    {'\n', {{0, 0x28}}},
    {'\t', {{0, 0x2b}}},
    {' ', {{0, 0x2c}}},
};

static const char *root;
static entry_t entries[MAX_ENTRIES];
static size_t entry_count;
static bool loaded;
static keyboard_layout_t loaded_layout;

void layout_init(const char *sd_root)
{
    root = sd_root;
    loaded = false;
}

static const entry_t *find(const entry_t *table, size_t count, uint32_t character)
{
    for (size_t i = 0; i < count; i++) {
        if (table[i].character == character) {
            return &table[i];
        }
    }
    return NULL;
}

static bool skip(const char **text, const char *prefix)
{
    size_t length = strlen(prefix);
    if (strncmp(*text, prefix, length) != 0) {
        return false;
    }
    *text += length;
    return true;
}

static bool read_hex_digit(const char **text, uint8_t *value)
{
    static const char DIGITS[] = "0123456789abcdef";
    const char *digit = **text != '\0' ? strchr(DIGITS, **text) : NULL;
    if (digit == NULL) {
        return false;
    }
    *value = (uint8_t)(*value << 4 | (digit - DIGITS));
    (*text)++;
    return true;
}

/* Only keys that print something: no Enter, no function or cursor keys. */
static bool prints(uint8_t usage)
{
    return (usage >= 0x04 && usage <= 0x27) || (usage >= 0x2c && usage <= 0x38) || usage == 0x64;
}

static bool read_stroke(const char **text, keystroke_t *stroke)
{
    *stroke = (keystroke_t){0};
    if (skip(text, "shift+")) {
        stroke->modifiers |= KEY_MODIFIER_SHIFT;
    }
    if (skip(text, "altgr+")) {
        stroke->modifiers |= MODIFIER_ALTGR;
    }
    return read_hex_digit(text, &stroke->usage) && read_hex_digit(text, &stroke->usage) && prints(stroke->usage);
}

static bool read_entry(const char *line, entry_t *entry)
{
    *entry = (entry_t){0};
    if (!utf8_next(&line, &entry->character) || entry->character <= ' ') {
        return false;
    }
    for (size_t i = 0; i < BOOTSTRAP_MAX_STROKES; i++) {
        if (!skip(&line, " ") || !read_stroke(&line, &entry->strokes[i])) {
            return false;
        }
        if (*line == '\0') {
            return true;
        }
    }
    return false;
}

static const char *add_line(const char *line)
{
    if (line[0] == '\0' || strncmp(line, "//", 2) == 0) {
        return NULL;
    }
    if (entry_count == MAX_ENTRIES) {
        return "too many characters";
    }
    entry_t entry;
    if (!read_entry(line, &entry)) {
        return "wrong format";
    }
    if (find(entries, entry_count, entry.character) != NULL) {
        return "the character is listed twice";
    }
    entries[entry_count++] = entry;
    return NULL;
}

static const char *load(keyboard_layout_t layout)
{
    static char error_text[96];
    static char text[FILE_SIZE];
    char path[160];
    size_t length;
    if (root == NULL) {
        return "there is no SD card with keyboard layouts";
    }
    loaded = false;
    entry_count = 0;
    snprintf(path, sizeof(path), "%s/layouts/%s.txt", root, layout_name(layout));
    const char *error = sd_file_read(path, text, sizeof(text), &length);
    if (error == NULL && strlen(text) != length) {
        error = "it is not a text file";
    }
    if (error != NULL) {
        snprintf(error_text, sizeof(error_text), "keyboard layout %s: %s", layout_name(layout), error);
        return error_text;
    }
    char *line = text;
    for (int number = 1; line != NULL; number++) {
        char *next = strchr(line, '\n');
        if (next != NULL) {
            *next++ = '\0';
        }
        /* Windows editors end lines with \r\n. */
        line[strcspn(line, "\r")] = '\0';
        error = add_line(line);
        if (error != NULL) {
            snprintf(error_text, sizeof(error_text), "keyboard layout %s, line %d: %s", layout_name(layout), number,
                     error);
            return error_text;
        }
        line = next;
    }
    loaded = true;
    loaded_layout = layout;
    return NULL;
}

static const char *missing(uint32_t character, keyboard_layout_t layout)
{
    static char text[80];
    snprintf(text, sizeof(text), "the %s keyboard layout has no character U+%04X", layout_name(layout),
             (unsigned)character);
    return text;
}

const char *layout_character(uint32_t character, keyboard_layout_t layout,
                             keystroke_t strokes[BOOTSTRAP_MAX_STROKES], size_t *count)
{
    if (!loaded || loaded_layout != layout) {
        const char *error = load(layout);
        if (error != NULL) {
            return error;
        }
    }
    const entry_t *entry = find(COMMON, sizeof(COMMON) / sizeof(COMMON[0]), character);
    if (entry == NULL) {
        entry = find(entries, entry_count, character);
    }
    if (entry == NULL) {
        return missing(character, layout);
    }
    memcpy(strokes, entry->strokes, sizeof(entry->strokes));
    *count = entry->strokes[1].usage != 0 ? 2 : 1;
    return NULL;
}
