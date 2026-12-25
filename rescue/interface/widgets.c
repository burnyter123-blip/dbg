#include "interface.h"
#include "pictures.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct item {
    int x, y, columns, rows, argument;
    enum zone zone;
    action *act;
    char *text;
    size_t room;
};
static struct item *items;
static int count, room, in_zone[ZONES];
/* A key moved the choice, so the page follows it. */
static bool follow;

struct view view;
enum zone zone = ZONE_PAGE;
int focus[ZONES];
int clicked_at = -1;
struct look look;

void choose_look(void)
{
    static const struct picture pictures[2][16] = {
        {LOGO_1, HEADER_1, ICON_HOUSE_1, ICON_FOLDER_1, ICON_FILE_1, ICON_WINDOWS_1, ICON_REPAIR_1, ICON_ACTIVITY_1,
         ICON_TERMINAL_1, ICON_RESTART_1, ICON_POWER_1, ICON_RIGHT_1, ICON_LEFT_1, ICON_TICK_1, ICON_ALERT_1, ICON_FINE_1},
        {LOGO_2, HEADER_2, ICON_HOUSE_2, ICON_FOLDER_2, ICON_FILE_2, ICON_WINDOWS_2, ICON_REPAIR_2, ICON_ACTIVITY_2,
         ICON_TERMINAL_2, ICON_RESTART_2, ICON_POWER_2, ICON_RIGHT_2, ICON_LEFT_2, ICON_TICK_2, ICON_ALERT_2, ICON_FINE_2},
    };
    const struct picture *p = pictures[scale - 1];
    bool one = scale == 1;
    look = (struct look){one ? &large_1 : &large_2, one ? &small_1 : &small_2, one ? &text_1 : &text_2,
        one ? &heading_1 : &heading_2, one ? &mono_1 : &mono_2, &p[0], &p[1], &p[2], &p[3], &p[4], &p[5], &p[6], &p[7],
        &p[8], &p[9], &p[10], &p[11], &p[12], &p[13], &p[14], &p[15], one ? &number_1 : &number_2};
}

const struct picture *find_picture(const char *name)
{
    static const struct {
        const char *name;
        struct picture pictures[2];
    } known[] = {
        {"folder", {ICON_FOLDER_1, ICON_FOLDER_2}}, {"grid2x2", {ICON_WINDOWS_1, ICON_WINDOWS_2}},
        {"life-buoy", {ICON_REPAIR_1, ICON_REPAIR_2}}, {"hard-drive", {ICON_DISK_1, ICON_DISK_2}},
        {"cpu", {ICON_CPU_1, ICON_CPU_2}}, {"memory-stick", {ICON_MEMORY_1, ICON_MEMORY_2}},
        {"circuit-board", {ICON_BOARD_1, ICON_BOARD_2}}, {"battery-medium", {ICON_BATTERY_1, ICON_BATTERY_2}},
        {"monitor", {ICON_MONITOR_1, ICON_MONITOR_2}}, {"network", {ICON_NETWORK_1, ICON_NETWORK_2}},
        {"usb", {ICON_USB_1, ICON_USB_2}}, {"gauge", {ICON_GAUGE_1, ICON_GAUGE_2}},
        {"thermometer", {ICON_HEAT_1, ICON_HEAT_2}}, {"heart-pulse", {ICON_HEALTH_1, ICON_HEALTH_2}},
        {"down", {ICON_DOWN_1, ICON_DOWN_2}}, {"unknown", {ICON_UNKNOWN_1, ICON_UNKNOWN_2}},
        {"copy", {ICON_CLONE_1, ICON_CLONE_2}}, {"lock", {ICON_LOCK_1, ICON_LOCK_2}},
    };
    for (size_t i = 0; i < sizeof(known) / sizeof(*known); i++) {
        if (!strcmp(name, known[i].name)) {
            return &known[i].pictures[scale - 1];
        }
    }
    return look.file;
}

void begin_items(void)
{
    count = 0;
    memset(in_zone, 0, sizeof(in_zone));
}

static struct item *new_item(enum zone in, int x, int y, int columns, int rows)
{
    if (count == room) {
        room = room ? room * 2 : 64;
        items = realloc(items, room * sizeof(*items));
    }
    items[count] = (struct item){.zone = in, .x = x, .y = y, .columns = columns, .rows = rows};
    return &items[count++];
}

bool add_item(enum zone in, int x, int y, int columns, int rows, action *act, int argument)
{
    struct item *item = new_item(in, x, y, columns, rows);
    item->act = act;
    item->argument = argument;
    return in_zone[in]++ == focus[in] && zone == in;
}

bool add_field(enum zone in, int x, int y, int columns, int rows, char *text, size_t size)
{
    struct item *item = new_item(in, x, y, columns, rows);
    item->text = text;
    item->room = size;
    return in_zone[in]++ == focus[in] && zone == in;
}

static struct item *chosen_item(void)
{
    int number = 0;
    for (int i = 0; i < count; i++) {
        if (items[i].zone == zone && number++ == focus[zone]) {
            return &items[i];
        }
    }
    return NULL;
}

static void keep_scroll_in_page(void)
{
    int most = view.length - (view.bottom - view.top);
    view.scroll = view.scroll > most ? most : view.scroll;
    view.scroll = view.scroll < 0 ? 0 : view.scroll;
}

bool end_items(void)
{
    bool again = false;
    int before = view.scroll;
    view.length = view.end + view.scroll - view.top;
    for (int i = 0; i < ZONES; i++) {
        if (focus[i] >= in_zone[i] && focus[i] > 0) {
            focus[i] = in_zone[i] ? in_zone[i] - 1 : 0;
            again = true;
        }
    }
    const struct item *item = chosen_item();
    if (follow && item && zone == ZONE_PAGE) {
        int margin = UNIT(12), above = view.top + margin - item->y, below = item->y + item->rows + margin - view.bottom;
        view.scroll += below > 0 ? below : above > 0 ? -above : 0;
    }
    follow = false;
    keep_scroll_in_page();
    return again || before != view.scroll;
}

static int index_in_zone(const struct item *item)
{
    int number = 0;
    for (const struct item *other = items; other < item; other++) {
        number += other->zone == item->zone;
    }
    return number;
}

static void choose(const struct item *item)
{
    zone = item->zone;
    focus[zone] = index_in_zone(item);
    follow = true;
}

/* The nearest item of the same zone in a direction, or NULL. */
static struct item *neighbour(const struct item *from, enum key key)
{
    struct item *best = NULL;
    double least = 1e9;
    for (struct item *item = items; item < items + count; item++) {
        int right = item->x + item->columns / 2 - from->x - from->columns / 2;
        int down = item->y + item->rows / 2 - from->y - from->rows / 2;
        bool same_line = abs(down) < (item->rows + from->rows) / 2;
        bool there = key == UP ? down < 0 && !same_line : key == DOWN ? down > 0 && !same_line :
            same_line && (key == LEFT ? right < 0 : right > 0);
        double distance = key == UP || key == DOWN ? abs(down) + abs(right) / 1000. : abs(right);
        if (item->zone == from->zone && item != from && there && distance < least) {
            best = item;
            least = distance;
        }
    }
    return best;
}

static bool enter_zone(enum zone next)
{
    if (in_zone[next] == 0) {
        return false;
    }
    zone = next;
    /* The button at the top is wanted more often than the way back. */
    focus[ZONE_HEADER] = next == ZONE_HEADER ? in_zone[next] - 1 : focus[ZONE_HEADER];
    return true;
}

static void leave_zone(enum key key)
{
    if (key == LEFT && zone != ZONE_DIALOG) {
        enter_zone(ZONE_SIDE);
    } else if (key == RIGHT && zone == ZONE_SIDE && !enter_zone(ZONE_PAGE)) {
        enter_zone(ZONE_HEADER);
    } else if (key == UP && zone == ZONE_PAGE && view.scroll == 0) {
        enter_zone(ZONE_HEADER);
    }
}

void scroll_by(int rows)
{
    view.scroll += rows;
    keep_scroll_in_page();
}

static void go(enum key key)
{
    const struct item *item = chosen_item();
    struct item *next = item ? neighbour(item, key) : NULL;
    bool vertical = key == UP || key == DOWN;
    int step = key == UP ? -UNIT(60) : UNIT(60), before = view.scroll;
    /* Text between two choices is read by scrolling. */
    bool far = next && zone == ZONE_PAGE && (next->y > view.bottom + UNIT(60) || next->y + next->rows < view.top - UNIT(60));
    if (next && !far) {
        choose(next);
        return;
    }
    if (vertical && (zone == ZONE_PAGE || zone == ZONE_HEADER)) {
        if (zone == ZONE_HEADER && key == DOWN && in_zone[ZONE_PAGE]) {
            enter_zone(ZONE_PAGE);
            follow = true;
            return;
        }
        scroll_by(step);
    }
    if (view.scroll == before) {
        leave_zone(key);
    }
}

static void next_zone(int step)
{
    if (zone == ZONE_DIALOG) {
        focus[zone] = (focus[zone] + 1) % (in_zone[zone] ? in_zone[zone] : 1);
        return;
    }
    enum zone next = zone;
    do {
        next = (next + ZONE_DIALOG + step) % ZONE_DIALOG;
    } while (in_zone[next] == 0 && next != zone);
    enter_zone(next);
    follow = true;
}

/* In a form, Tab goes through its fields before it leaves them. */
static bool next_field(const struct item *item, int step)
{
    int next = focus[zone] + step;
    if (item == NULL || item->text == NULL || next < 0 || next >= in_zone[zone]) {
        return false;
    }
    focus[zone] = next;
    follow = true;
    return true;
}

static void edit(struct item *item, enum key key, const char *text, int length)
{
    size_t size = strlen(item->text);
    if (key == ERASE) {
        while (size > 0 && (item->text[--size] & 0xc0) == 0x80) {
        }
        item->text[size] = 0;
    } else if (size + length < item->room) {
        memcpy(item->text + size, text, length);
        item->text[size + length] = 0;
    }
}

static void activate(struct item *item)
{
    if (item->act) {
        item->act(item->argument);
    } else {
        go(DOWN);
    }
}

bool press_key(enum key key, const char *text, int length)
{
    struct item *item = chosen_item();
    pointer.visible = false;
    clicked_at = -1;
    if (item && item->text && (key == TEXT || key == SPACE || key == ERASE)) {
        edit(item, key, text, length);
        return true;
    }
    if (key == UP || key == DOWN || key == LEFT || key == RIGHT) {
        go(key);
    } else if (key == PAGE_UP || key == PAGE_DOWN) {
        scroll_by((key == PAGE_UP ? -1 : 1) * (view.bottom - view.top - UNIT(60)));
    } else if (key == FIRST || key == LAST) {
        focus[zone] = key == FIRST || in_zone[zone] == 0 ? 0 : in_zone[zone] - 1;
        scroll_by(key == FIRST ? -(1 << 28) : 1 << 28);
        follow = true;
    } else if (key == NEXT || key == PREVIOUS) {
        if (!next_field(item, key == NEXT ? 1 : -1)) {
            next_zone(key == NEXT ? -1 : 1);
        }
    } else if (key == BACK || key == ERASE) {
        go_back();
    } else if (key == ENTER || key == SPACE) {
        if (item) {
            activate(item);
        }
    } else {
        return false;
    }
    return true;
}

static struct item *item_at_pointer(void)
{
    for (struct item *item = items + count - 1; item >= items; item--) {
        bool seen = item->zone != ZONE_PAGE || (pointer.y >= view.top && pointer.y < view.bottom);
        bool reachable = in_zone[ZONE_DIALOG] == 0 || item->zone == ZONE_DIALOG;
        if (seen && reachable && pointer.x >= item->x && pointer.x < item->x + item->columns && pointer.y >= item->y &&
            pointer.y < item->y + item->rows) {
            return item;
        }
    }
    return NULL;
}

bool point(void)
{
    const struct item *item = item_at_pointer();
    if (item == NULL || item == chosen_item()) {
        return false;
    }
    choose(item);
    follow = false;
    return true;
}

bool click(void)
{
    struct item *item = item_at_pointer();
    if (item == NULL) {
        return false;
    }
    choose(item);
    follow = false;
    if (item->act) {
        clicked_at = pointer.x - item->x;
        item->act(item->argument);
        clicked_at = -1;
    }
    return true;
}

/* How many bytes of the words fit; at least one letter. */
static int fitting(const char *words, const struct face *face, int columns)
{
    const char *end = words, *space = NULL;
    int wide = 0;
    while (*end) {
        const char *next = end;
        next_letter(&next);
        char letter[8] = "";
        memcpy(letter, end, next - end);
        wide += text_width(letter, face);
        if (wide > columns && end > words) {
            return space ? space - words : end - words;
        }
        if (*end == ' ') {
            space = end;
        }
        end = next;
    }
    return end - words;
}

int draw_wrapped(const char *words, const struct face *face, int x, int y, int columns, uint32_t color)
{
    do {
        int length = fitting(words, face, columns);
        char *part = strndup(words, length);
        draw_text(part, face, x, y, color);
        free(part);
        words += length;
        words += *words == ' ';
        y += face->height + UNIT(2);
    } while (*words);
    return y;
}

int draw_paragraph(const char *words, const struct face *face, int y, uint32_t color)
{
    return draw_wrapped(words, face, view.left, y, view.columns, color);
}

int draw_heading(const char *words, const char *below, int y)
{
    y = draw_wrapped(words, look.heading, view.left - UNIT(1), y, view.columns, INK) + UNIT(2);
    return *below ? draw_paragraph(below, look.text, y, FAINT) + UNIT(18) : y + UNIT(12);
}

/* How far the value stands from the left of its name. */
#define NAMES UNIT(150)

int draw_row(const char *name, const char *value, uint32_t color, int y, action *act, int argument)
{
    int rows = UNIT(40), inset = UNIT(12), x = view.left - inset, columns = view.columns + 2 * inset;
    int longest = view.columns * 6 / 10, long_name = text_width(name, look.text) + UNIT(16);
    int first = long_name < NAMES ? NAMES : long_name < longest ? long_name : longest;
    int text_at = y + (rows - look.text->height) / 2;
    if (add_item(ZONE_PAGE, x, y, columns, rows, act, argument)) {
        fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    }
    draw_text_within(name, look.text, view.left, text_at, first - UNIT(10), INK);
    draw_text_within(value, look.text, view.left + first, text_at, view.columns - first - UNIT(30), color);
    draw_picture(look.right, view.left + view.columns - look.right->width + UNIT(4), y + (rows - look.right->height) / 2, FAINT);
    return y + rows;
}

int draw_fact(const char *name, const char *value, uint32_t color, int y)
{
    int first = NAMES;
    draw_text_within(name, look.text, view.left, y, first - UNIT(10), FAINT);
    return draw_wrapped(value, look.text, view.left + first, y, view.columns - first, color) + UNIT(5);
}

int button_width(const char *words)
{
    return text_width(words, look.text) + UNIT(32);
}

int draw_button(enum zone in, const char *words, bool main, int x, int y, action *act, int argument)
{
    int columns = button_width(words), rows = UNIT(34);
    fill_round(x, y, columns, rows, rows / 2.0, main ? INK : CHOSEN);
    if (add_item(in, x, y, columns, rows, act, argument)) {
        int gap = UNIT(3);
        draw_ring(x - gap, y - gap, columns + 2 * gap, rows + 2 * gap, rows / 2.0 + gap, 1.5 * scale, main ? INK : FAINT);
    }
    draw_text(words, look.text, x + UNIT(16), y + (rows - look.text->height) / 2, main ? PAGE : INK);
    return x + columns;
}

void draw_progress(double part, int y)
{
    int rows = UNIT(6);
    fill_round(view.left, y, view.columns, rows, rows / 2.0, TRACK);
    fill_round(view.left, y, fmax(view.columns * fmin(part, 1), rows), rows, rows / 2.0, INK);
}

void draw_box(int x, int y, bool on, bool inherited)
{
    int size = UNIT(17);
    if (on) {
        fill_round(x, y, size, size, UNIT(5), inherited ? FAINT : INK);
        draw_scaled(look.tick, x + UNIT(2), y + UNIT(2), size - 2 * UNIT(2), PAGE);
    } else {
        draw_ring(x, y, size, size, UNIT(5), 1.5 * scale, FAINT);
    }
}

int draw_steps(const struct job *job, const char *kind, bool plan, int y)
{
    int last = -1, number = 0;
    for (int i = 0; i < job->count; i++) {
        last = is_kind(&job->records[i], kind) ? i : last;
    }
    for (int i = 0; i <= last; i++) {
        char words[16];
        const struct record *record = &job->records[i];
        if (!is_kind(record, kind)) {
            continue;
        }
        bool now = !plan && i == last && !find_record(job, "ready");
        snprintf(words, sizeof(words), "%d", ++number);
        if (plan || now) {
            draw_text(words, look.text, view.left + UNIT(4), y, FAINT);
        } else {
            draw_picture(look.fine, view.left, y + UNIT(2), GOOD);
        }
        y = draw_wrapped(record->field[1], look.text, view.left + UNIT(32), y, view.columns - UNIT(32), INK) + UNIT(8);
    }
    return y;
}

const char *size_words(double bytes, int thousand, char *words, size_t size)
{
    const char *units[] = {"bytes", "KB", "MB", "GB", "TB"};
    int unit = 0;
    while (bytes >= thousand - .5 && unit < 4) {
        bytes /= thousand;
        unit++;
    }
    snprintf(words, size, unit > 0 && bytes < 10 ? "%.1f %s" : "%.0f %s", bytes, units[unit]);
    return words;
}

void to_top(void)
{
    view.scroll = 0;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
}
