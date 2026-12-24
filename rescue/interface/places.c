/* Where files and images lie: folders to look into, and network shares, which
 * are opened once and are then there for every page. */
#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

struct job shares;
static struct job opening;
static char address[256], user[128], password[128];

/* folders */

static void list_folder(struct folder *folder)
{
    char *command[] = {"rescue-copy", "--list", folder->path, NULL};
    folder->count = 0;
    start_job(&folder->listing, command);
    view.scroll = 0;
    focus[ZONE_PAGE] = 0;
}

void open_folder(struct folder *folder, const char *top)
{
    snprintf(folder->top, sizeof(folder->top), "%s", top);
    snprintf(folder->path, sizeof(folder->path), "%s", top);
    *folder->left = 0;
    list_folder(folder);
}

void enter_folder(struct folder *folder, const char *name)
{
    size_t length = strlen(folder->path);
    snprintf(folder->path + length, sizeof(folder->path) - length, "/%s", name);
    list_folder(folder);
}

bool leave_folder(struct folder *folder)
{
    char *slash = strrchr(folder->path, '/');
    if (!strcmp(folder->path, folder->top)) {
        return false;
    }
    snprintf(folder->left, sizeof(folder->left), "%s", slash + 1);
    *slash = 0;
    list_folder(folder);
    return true;
}

static int compare(const void *one, const void *other)
{
    const struct record *a = *(const struct record **)one, *b = *(const struct record **)other;
    int kinds = is_kind(b, "folder") - is_kind(a, "folder");
    return kinds ? kinds : strcasecmp(a->field[1], b->field[1]);
}

void folder_ended(struct folder *folder)
{
    const struct job *listing = &folder->listing;
    if (listing->running || listing->count == 0 || folder->count) {
        return;
    }
    folder->entries = realloc(folder->entries, listing->count * sizeof(*folder->entries));
    for (int i = 0; i < listing->count; i++) {
        if (is_kind(&listing->records[i], "folder") || is_kind(&listing->records[i], "file")) {
            folder->entries[folder->count++] = &listing->records[i];
        }
    }
    qsort(folder->entries, folder->count, sizeof(*folder->entries), compare);
    for (int i = 0; i < folder->count && *folder->left; i++) {
        if (!strcmp(folder->entries[i]->field[1], folder->left)) {
            focus[ZONE_PAGE] = i;
        }
    }
    *folder->left = 0;
}

int draw_file(const struct record *entry, enum tick tick, action *act, int number, int y)
{
    int rows = UNIT(34), inset = UNIT(12), x = view.left - inset, columns = view.columns + 2 * inset;
    bool chosen = add_item(ZONE_PAGE, x, y, columns, rows, act, number);
    if (y + rows < view.top || y > view.bottom) {
        return y + rows;
    }
    if (chosen) {
        fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    }
    char words[32];
    int text_at = y + (rows - look.text->height) / 2, left = view.left, right = view.left + view.columns;
    bool folder = is_kind(entry, "folder");
    if (tick != NO_BOX) {
        draw_box(left, y + (rows - UNIT(17)) / 2, tick != NOT_TICKED, tick == TICKED_ABOVE);
        left += UNIT(30);
    }
    draw_picture(folder ? look.folder : look.file, left, y + (rows - look.file->height) / 2, FAINT);
    draw_text_within(entry->field[1], look.text, left + UNIT(28), text_at, right - left - UNIT(130), INK);
    if (folder) {
        draw_picture(look.right, right - look.right->width + UNIT(4), y + (rows - look.right->height) / 2, FAINT);
    } else {
        size_words(atof(entry->field[2]), 1000, words, sizeof(words));
        draw_text(words, look.small, right - text_width(words, look.small), y + (rows - look.small->height) / 2, FAINT);
    }
    return y + rows;
}

bool draw_folder_state(const struct folder *folder, int y)
{
    const struct record *error = find_record(&folder->listing, "error");
    if (!folder->listing.running && !error && folder->count) {
        return false;
    }
    draw_paragraph(folder->listing.running ? "Reading the folder" : error ? "This folder cannot be read. Go back and try another one."
        : "This folder is empty.", look.text, y, error ? BAD : FAINT);
    return true;
}

/* shares */

void list_shares(void)
{
    char *command[] = {"rescue-share", "list", NULL};
    start_job(&shares, command);
}

int draw_shares(action *choose, action *open_new, int y)
{
    for (int i = 0; i < shares.count; i++) {
        const struct record *share = &shares.records[i];
        bool lost = !strcmp(share->field[4], "lost");
        if (is_kind(share, "share")) {
            y = draw_row(share->field[1], lost ? "does not answer" : share->field[3], lost ? WARN : MUTE, y, choose, i);
        }
    }
    return draw_row("Network share", "open a folder of another PC or a NAS", MUTE, y, open_new, 0);
}

int draw_field(const char *name, char *text, size_t size, bool hidden, int y)
{
    int first = UNIT(110), rows = UNIT(38), x = view.left + first, columns = view.columns - first;
    char shown[256] = "";
    for (size_t i = 0; hidden && i < strlen(text) && i < 80; i++) {
        strcat(shown, "\u2022");
    }
    draw_text(name, look.text, view.left, y + (rows - look.text->height) / 2, FAINT);
    fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    bool chosen = add_field(ZONE_PAGE, x, y, columns, rows, text, size);
    int end = draw_text(hidden ? shown : text, look.text, x + UNIT(12), y + (rows - look.text->height) / 2, INK);
    if (chosen) {
        draw_ring(x, y, columns, rows, UNIT(8), 1.5 * scale, FAINT);
        fill(end + scale, y + UNIT(10), UNIT(2), rows - UNIT(20), INK);
    }
    return y + rows + UNIT(10);
}

void begin_share_form(void)
{
    clear_job(&opening);
    to_top();
}

static void open_share(int unused)
{
    char *command[] = {"rescue-share", "open", address, *user ? user : NULL, NULL};
    char line[sizeof(password) + 2];
    if (opening.running) {
        return;
    }
    snprintf(line, sizeof(line), "%s\n", password);
    start_job_with(&opening, command, line);
    explicit_bzero(line, sizeof(line));
}

void draw_share_form(int y)
{
    const struct record *error = find_record(&opening, "error");
    y = draw_heading("Network share", "Write its address as //server/share. The name and the password are those of the share; many need none. It stays open until the PC restarts.", y);
    y = draw_field("Address", address, sizeof(address), false, y);
    y = draw_field("Name", user, sizeof(user), false, y);
    y = draw_field("Password", password, sizeof(password), true, y);
    if (error || opening.running) {
        y = draw_wrapped(error ? error->field[1] : "Opening the share", look.text, view.left + UNIT(110), y, view.columns - UNIT(110),
                         error ? BAD : FAINT);
    }
    draw_button(ZONE_PAGE, "Open", true, view.left + UNIT(110), y + UNIT(8), open_share, 0);
    view.end = y + UNIT(60);
}

bool share_opened(void)
{
    bool open = find_record(&opening, "share");
    if (opening.running || opening.count == 0) {
        return false;
    }
    explicit_bzero(password, sizeof(password));
    if (open) {
        clear_job(&opening);
    }
    return open;
}
