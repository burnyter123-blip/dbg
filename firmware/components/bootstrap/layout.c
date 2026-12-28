#include "layout.h"

#include "utf8.h"
#include <errno.h>
#include <stdio.h>
#include <string.h>

#define PACK "%s/layouts/keyboards.pack"
#define LINE_SIZE 96
#define MAX_ENTRIES 176
#define MAX_LAYOUTS 32

typedef struct {
    uint32_t character;
    keystroke_t strokes[LAYOUT_MAX_STROKES];
} entry_t;

static const entry_t COMMON[] = {
    {'\n', {{0, 0x28}}},
    {'\t', {{0, 0x2b}}},
    {' ', {{0, 0x2c}}},
};

static const char *root;
static char names[MAX_LAYOUTS][LAYOUT_NAME_SIZE];
static const char *listed[MAX_LAYOUTS];
static int name_count;
static entry_t entries[MAX_ENTRIES];
static size_t entry_count;
static pc_keyboard_t loaded;

static const char *open_pack(FILE **file)
{
    char path[64];
    *file = NULL;
    if (root == NULL) {
        return "there is no SD card with keyboard layouts";
    }
    snprintf(path, sizeof(path), PACK, root);
    *file = fopen(path, "r");
    if (*file != NULL) {
        return NULL;
    }
    return errno == ENOENT ? "the keyboard layouts are not on the SD card; update its files" : "the SD card cannot be read";
}

static bool next_line(FILE *file, char line[LINE_SIZE])
{
    if (fgets(line, LINE_SIZE, file) == NULL) {
        return false;
    }
    line[strcspn(line, "\r\n")] = '\0';
    return true;
}

static bool read_heading(const char *line, char name[LAYOUT_NAME_SIZE])
{
    size_t length = strspn(line + (line[0] == '['), "abcdefghijklmnopqrstuvwxyz0123456789-");
    if (line[0] != '[' || length == 0 || length >= LAYOUT_NAME_SIZE || line[1 + length] != ']') {
        return false;
    }
    memcpy(name, line + 1, length);
    name[length] = '\0';
    return true;
}

void layout_init(const char *sd_root)
{
    char line[LINE_SIZE];
    FILE *file;
    root = sd_root;
    loaded.layout = NULL;
    name_count = 0;
    if (open_pack(&file) != NULL) {
        return;
    }
    while (name_count < MAX_LAYOUTS && next_line(file, line)) {
        if (read_heading(line, names[name_count])) {
            listed[name_count] = names[name_count];
            name_count++;
        }
    }
    fclose(file);
}

const char *const *layout_names(int *count)
{
    *count = name_count;
    return listed;
}

const char *layout_find(const char *name, const char **error)
{
    FILE *file;
    for (int i = 0; i < name_count; i++) {
        if (strcmp(names[i], name) == 0) {
            return names[i];
        }
    }
    *error = open_pack(&file);
    if (file != NULL) {
        fclose(file);
        *error = "the SD card has no such keyboard layout";
    }
    return NULL;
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
        stroke->modifiers |= KEY_MODIFIER_ALTGR;
    }
    return read_hex_digit(text, &stroke->usage) && read_hex_digit(text, &stroke->usage) && prints(stroke->usage);
}

static bool read_entry(const char *line, os_mode_t os, entry_t *entry, bool *is_wanted)
{
    *entry = (entry_t){0};
    *is_wanted = true;
    if (!utf8_next(&line, &entry->character) || entry->character <= ' ') {
        return false;
    }
    for (size_t i = 0; i < LAYOUT_MAX_STROKES; i++) {
        if (!skip(&line, " ") || !read_stroke(&line, &entry->strokes[i])) {
            return false;
        }
        if (*line == '\0') {
            return true;
        }
        if (strcmp(line, " windows") == 0 || strcmp(line, " linux") == 0) {
            *is_wanted = strcmp(line + 1, os_name(os)) == 0;
            return true;
        }
    }
    return false;
}

static const char *add_line(const char *line, os_mode_t os)
{
    entry_t entry;
    bool is_wanted;
    if (line[0] == '\0' || strncmp(line, "//", 2) == 0) {
        return NULL;
    }
    if (!read_entry(line, os, &entry, &is_wanted)) {
        return "wrong format";
    }
    if (!is_wanted) {
        return NULL;
    }
    if (entry_count == MAX_ENTRIES) {
        return "too many characters";
    }
    if (find(entries, entry_count, entry.character) != NULL) {
        return "the character is listed twice";
    }
    entries[entry_count++] = entry;
    return NULL;
}

static const char *read_layout(FILE *file, const pc_keyboard_t *pc)
{
    static char error_text[96];
    char line[LINE_SIZE], name[LAYOUT_NAME_SIZE];
    bool is_inside = false;
    for (int number = 1; next_line(file, line); number++) {
        if (read_heading(line, name)) {
            if (is_inside) {
                break;
            }
            is_inside = strcmp(name, pc->layout) == 0;
        } else if (is_inside) {
            const char *error = add_line(line, pc->os);
            if (error != NULL) {
                snprintf(error_text, sizeof(error_text), "keyboard layout %s, line %d: %s", pc->layout, number, error);
                return error_text;
            }
        }
    }
    if (ferror(file)) {
        return "the SD card cannot be read";
    }
    return is_inside ? NULL : "the SD card has no such keyboard layout";
}

static const char *load(const pc_keyboard_t *pc)
{
    FILE *file;
    if (loaded.layout != NULL && strcmp(loaded.layout, pc->layout) == 0 && loaded.os == pc->os) {
        return NULL;
    }
    loaded.layout = NULL;
    entry_count = 0;
    const char *error = open_pack(&file);
    if (error == NULL) {
        error = read_layout(file, pc);
        fclose(file);
    }
    if (error == NULL) {
        loaded = *pc;
    }
    return error;
}

static const char *missing(uint32_t character, const char *layout)
{
    static char text[80];
    snprintf(text, sizeof(text), "the %s keyboard layout has no character U+%04X", layout, (unsigned)character);
    return text;
}

const char *layout_character(uint32_t character, const pc_keyboard_t *pc, keystroke_t strokes[LAYOUT_MAX_STROKES], size_t *count)
{
    const char *error = load(pc);
    if (error != NULL) {
        return error;
    }
    const entry_t *entry = find(COMMON, sizeof(COMMON) / sizeof(COMMON[0]), character);
    if (entry == NULL) {
        entry = find(entries, entry_count, character);
    }
    if (entry == NULL) {
        return missing(character, pc->layout);
    }
    memcpy(strokes, entry->strokes, sizeof(entry->strokes));
    *count = entry->strokes[1].usage != 0 ? 2 : 1;
    return NULL;
}

const char *layout_type(const char *text, const pc_keyboard_t *pc, press_t press)
{
    while (*text != '\0') {
        uint32_t character;
        if (!utf8_next(&text, &character)) {
            return "text is not valid UTF-8";
        }
        keystroke_t strokes[LAYOUT_MAX_STROKES];
        size_t count;
        const char *error = layout_character(character, pc, strokes, &count);
        for (size_t i = 0; press != NULL && error == NULL && i < count; i++) {
            error = press(strokes[i]);
        }
        if (error != NULL) {
            return error;
        }
    }
    return NULL;
}

uint8_t layout_letter_usage(char letter, const pc_keyboard_t *pc)
{
    const entry_t *entry = load(pc) == NULL ? find(entries, entry_count, (uint8_t)letter) : NULL;
    bool is_plain = entry != NULL && entry->strokes[0].modifiers == 0 && entry->strokes[1].usage == 0;
    return is_plain ? entry->strokes[0].usage : (uint8_t)(0x04 + letter - 'a');
}
