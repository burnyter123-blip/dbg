#include "interface.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Seconds until a new number has arrived. */
#define ARRIVES .5
/* How far a value stands from the left of its name. */
#define NAMES UNIT(150)

/* Which of the values that are hidden at first are shown, one bit for each. */
static unsigned opened;
static bool moving;
/* The number of the score that is shown, and the one before it. */
static struct {
    int from, to;
    double since;
} score = {.to = -1};

uint32_t color_of(const char *state)
{
    return !strcmp(state, "fail") ? BAD : !strcmp(state, "care") ? WARN : !strcmp(state, "good") ? GOOD : FAINT;
}

static bool is_bad(const char *state)
{
    return !strcmp(state, "fail") || !strcmp(state, "care");
}

/* The sign of a state, so that the color is never the only one. */
static const struct picture *sign_of(const char *state)
{
    return is_bad(state) ? look.alert : !strcmp(state, "good") ? look.fine : find_picture("unknown");
}

static uint32_t mix(uint32_t color, int percent)
{
    uint32_t mixed = 0;
    for (int shift = 0; shift < 24; shift += 8) {
        int below = PAGE >> shift & 255, above = color >> shift & 255;
        mixed |= (uint32_t)(below + (above - below) * percent / 100) << shift;
    }
    return mixed;
}

static void draw_middle(const char *words, const struct face *face, int x, int y, uint32_t color)
{
    draw_text(words, face, x - text_width(words, face) / 2, y - face->height / 2, color);
}

static void draw_icon(const struct picture *picture, int x, int y, uint32_t color)
{
    draw_picture(picture, x - picture->width / 2, y - picture->height / 2, color);
}

static int number_of(const char *text, int most)
{
    int number = atoi(text);
    return number < 0 ? 0 : number > most ? most : number;
}

/* From 0 to 1: how far the score is on its way to a new number. */
static double arrival(int number)
{
    if (number != score.to) {
        score.from = score.to < 0 ? 0 : score.to;
        score.to = number;
        score.since = seconds();
    }
    double part = fmin((seconds() - score.since) / ARRIVES, 1);
    moving |= part < 1;
    return 1 - pow(1 - part, 3);
}

bool displays_move(void)
{
    return moving;
}

static const struct record *next_area(const struct job *job, int *at)
{
    while (*at < job->count) {
        const struct record *record = &job->records[(*at)++];
        if (is_kind(record, "segment")) {
            return record;
        }
    }
    return NULL;
}

/* segment NAME SIZE STATE TEXT MODULE COST: the ring has one part for each. */
static void draw_areas(const struct job *job, int x, int y, int radius, double line)
{
    double sum = 0, turn = 0, gap = (line + UNIT(4)) / (2 * M_PI * radius);
    const struct record *area;
    for (int at = 0; (area = next_area(job, &at)) != NULL;) {
        sum += atoi(area->field[2]);
    }
    for (int at = 0; (area = next_area(job, &at)) != NULL;) {
        double part = atoi(area->field[2]) / sum;
        bool known = strcmp(area->field[3], "unknown");
        draw_arc(x, y, radius, line, turn + gap / 2, turn + part - gap / 2, known ? color_of(area->field[3]) : 0x4a4a4a);
        turn += part;
    }
}

static int score_module(void)
{
    return module_named("score") - modules;
}

/* score NUMBER STATE TEXT ADVICE CHECKED */
static void draw_score_ring(const struct job *job, bool wait, int x, int y, int size)
{
    const struct record *result = find_record(job, "score");
    bool known = !wait && *result->field[1];
    uint32_t color = known ? color_of(result->field[2]) : FAINT;
    int middle_x = x + size / 2, middle_y = y + size / 2, inner = size - UNIT(18);
    char words[8] = "-";
    if (known) {
        int number = atoi(result->field[1]);
        double part = arrival(number);
        snprintf(words, sizeof(words), "%d", (int)lround(score.from + (number - score.from) * part));
    }
    fill_round(x + UNIT(9), y + UNIT(9), inner, inner, inner / 2., mix(color, 14));
    draw_areas(job, middle_x, middle_y, size / 2 - UNIT(4), UNIT(5));
    draw_middle(words, look.number, middle_x, middle_y, known && strcmp(result->field[2], "unknown") ? color : MUTE);
}

static int module_number(const char *name)
{
    const struct module *module = module_named(name);
    return module >= modules && module < modules + module_count ? module - modules : -1;
}

/* An area beside the ring: its sign, its name and what it costs. */
static void draw_area_name(const struct record *area, int x, int y, int columns, int rows)
{
    const char *state = area->field[3];
    int number = module_number(area->field[5]), text_at = y + (rows - look.text->height) / 2, inset = UNIT(8);
    char cost[16] = "";
    if (number >= 0 && add_item(ZONE_PAGE, x - inset, y, columns + inset, rows, open_check, number)) {
        fill_round(x - inset, y, columns + inset, rows, UNIT(8), CHOSEN);
    }
    if (atoi(area->field[6]) > 0) {
        snprintf(cost, sizeof(cost), "-%s", area->field[6]);
    }
    draw_icon(sign_of(state), x + UNIT(9), y + rows / 2, color_of(state));
    draw_text(cost, look.text, x + columns - UNIT(4) - text_width(cost, look.text), text_at, INK);
    draw_text_within(area->field[1], look.text, x + UNIT(28), text_at, columns - UNIT(74), strcmp(state, "unknown") ? INK : FAINT);
}

int draw_score(const struct job *job, bool wait, int y)
{
    const struct record *area, *result = find_record(job, "score");
    int size = UNIT(148), left = view.left + size + UNIT(36), gap = UNIT(28), rows = UNIT(32);
    int columns = (view.columns - size - UNIT(36) - gap) / 2;
    int count = 0, all = 0;
    moving = false;
    if (add_item(ZONE_PAGE, view.left, y, size, size, open_check, score_module())) {
        int around = UNIT(5);
        draw_ring(view.left - around, y - around, size + 2 * around, size + 2 * around, size / 2. + around, 1.5 * scale, FAINT);
    }
    draw_score_ring(job, wait, view.left, y, size);
    for (int at = 0; next_area(job, &at) != NULL;) {
        all++;
    }
    int lines = (all + 1) / 2, top = y + (size - lines * rows) / 2;
    for (int at = 0; (area = next_area(job, &at)) != NULL; count++) {
        draw_area_name(area, left + count / lines * (columns + gap), top + count % lines * rows, columns, rows);
    }
    return draw_wrapped(result->field[5], look.small, view.left, y + size + UNIT(14), view.columns, FAINT) + UNIT(14);
}

int draw_score_page(const struct job *job, int y)
{
    const struct record *area, *result = find_record(job, "score"), *hint = find_record(job, "hint");
    int size = UNIT(148), left = view.left + size + UNIT(36), columns = view.columns - size - UNIT(36);
    moving = false;
    if (result == NULL) {
        return y;
    }
    draw_score_ring(job, false, view.left, y, size);
    int below = draw_wrapped(result->field[3], look.large, left, y + UNIT(38), columns, INK) + UNIT(4);
    if (*result->field[4]) {
        below = draw_wrapped(result->field[4], look.text, left, below, columns, MUTE) + UNIT(4);
    }
    draw_wrapped(result->field[5], look.small, left, below, columns, FAINT);
    y += size + UNIT(22);
    for (int at = 0; (area = next_area(job, &at)) != NULL;) {
        int rows = UNIT(40), text_at = y + (rows - look.text->height) / 2, inset = UNIT(12), end = view.left + view.columns;
        int number = module_number(area->field[5]);
        char cost[16];
        if (number >= 0 && add_item(ZONE_PAGE, view.left - inset, y, view.columns + 2 * inset, rows, open_check, number)) {
            fill_round(view.left - inset, y, view.columns + 2 * inset, rows, UNIT(8), CHOSEN);
        }
        snprintf(cost, sizeof(cost), strcmp(area->field[3], "unknown") ? "-%s" : "", area->field[6]);
        const char *words = strcmp(cost, "-0") ? cost : "0";
        draw_icon(sign_of(area->field[3]), view.left + UNIT(9), y + rows / 2, color_of(area->field[3]));
        draw_text_within(area->field[1], look.text, view.left + UNIT(30), text_at, NAMES - UNIT(36), INK);
        draw_text_within(area->field[4], look.text, view.left + NAMES, text_at, view.columns - NAMES - UNIT(60), MUTE);
        draw_text(words, look.text, end - text_width(words, look.text), text_at, strcmp(words, "0") ? INK : FAINT);
        y += rows;
    }
    return hint ? draw_paragraph(hint->field[1], look.small, y + UNIT(14), FAINT) : y;
}

/* part NAME MORE ICON */
static int draw_part(const struct record *record, bool first, int y)
{
    int x = view.left;
    y += first ? 0 : UNIT(24);
    if (*record->field[3]) {
        const struct picture *icon = find_picture(record->field[3]);
        draw_picture(icon, x, y + (look.text->height - icon->height) / 2, MUTE);
        x += UNIT(28);
    }
    x = draw_text(record->field[1], look.text, x, y, INK) + UNIT(10);
    draw_text_within(record->field[2], look.text, x, y, view.left + view.columns - x, FAINT);
    return y + UNIT(32);
}

static void draw_bar(int x, int y, int columns, double part, uint32_t color)
{
    int rows = UNIT(6);
    fill_round(x, y, columns, rows, rows / 2., TRACK);
    fill_round(x, y, fmax(columns * part, rows), rows, rows / 2., color);
}

/* meter NAME VALUE PERCENT STATE MEANING, scale NAME VALUE PERCENT */
static int draw_meter(const struct record *record, int y)
{
    const char *const *field = record->field;
    bool compare = is_kind(record, "scale");
    /* Names of disks are longer than those of values. What is compared has to
     * be as wide as they are. */
    int x = view.left + NAMES, columns = view.columns - NAMES, room = NAMES - UNIT(12);
    if (compare || text_width(field[1], look.text) > room) {
        draw_text_within(field[1], look.text, view.left, y, view.columns - text_width(field[2], look.text) - UNIT(20),
                         compare ? FAINT : INK);
        draw_text(field[2], look.text, view.left + view.columns - text_width(field[2], look.text), y, compare ? FAINT : INK);
        x = view.left;
        columns = view.columns;
    } else {
        draw_text(field[1], look.text, view.left, y, FAINT);
        int end = draw_text_within(field[2], look.text, x, y, columns - UNIT(24), INK);
        if (is_bad(field[4])) {
            draw_icon(look.alert, end + UNIT(17), y + look.text->height / 2, color_of(field[4]));
        }
    }
    y += look.text->height + UNIT(5);
    if (*field[3]) {
        draw_bar(x, y, columns, number_of(field[3], 100) / 100., compare ? 0x6a6a6a : *field[4] ? color_of(field[4]) : MUTE);
        y += UNIT(12);
    }
    if (*field[5] && !compare) {
        y = draw_wrapped(field[5], look.small, x, y, columns, FAINT);
    }
    return y + UNIT(14);
}

/* condition PERCENT STATE TEXT MEANING */
static int draw_condition(const struct record *record, int y)
{
    const char *const *field = record->field;
    int size = UNIT(64), x = view.left + size / 2, middle = y + size / 2, left = view.left + size + UNIT(20), radius = size / 2 - UNIT(3);
    uint32_t color = color_of(field[2]);
    double part = *field[1] ? number_of(field[1], 100) / 100. : 1;
    int inner = size - UNIT(14);
    fill_round(view.left + UNIT(7), y + UNIT(7), inner, inner, inner / 2., mix(color, 14));
    draw_arc(x, middle, radius, UNIT(4), 0, .9999, part < 1 ? TRACK : color);
    if (part < 1 && part > 0) {
        draw_arc(x, middle, radius, UNIT(4), 0, part, color);
    }
    if (*field[1]) {
        draw_middle(field[1], look.large, x, middle, color);
    } else {
        draw_icon(is_bad(field[2]) ? look.alert : !strcmp(field[2], "good") ? look.tick : find_picture("unknown"), x, middle, color);
    }
    int columns = view.columns - size - UNIT(20);
    int below = draw_wrapped(field[3], look.large, left, y + UNIT(8), columns, INK);
    below = draw_wrapped(field[4], look.small, left, below, columns, MUTE);
    return (below > y + size ? below : y + size) + UNIT(18);
}

/* Stripes: what is there cannot be seen. */
static void fill_stripes(int x, int y, int columns, int rows, uint32_t color)
{
    fill(x, y, columns, rows, mix(color, 35));
    for (int row = 0; row < rows; row++) {
        for (int column = 0; column < columns; column++) {
            if ((column + row) % UNIT(8) < UNIT(3)) {
                blend(x + column, y + row, color, 255);
            }
        }
    }
}

static uint32_t color_of_kind(const char *kind)
{
    return !strcmp(kind, "windows") ? WINDOWS : !strcmp(kind, "linux") ? LINUX : !strcmp(kind, "data") ? MUTE :
        !strcmp(kind, "boot") ? 0x7a7a7a : !strcmp(kind, "locked") ? FAINT : !strcmp(kind, "free") ? TRACK : 0x565656;
}

/* A part of the map: what is used is full, the rest is pale. */
static void draw_piece(const struct record *piece, int x, int y, int columns, int rows)
{
    uint32_t color = color_of_kind(piece->field[3]);
    if (!strcmp(piece->field[3], "locked")) {
        fill_stripes(x, y, columns, rows, color);
        return;
    }
    fill(x, y, columns, rows, *piece->field[5] ? mix(color, 35) : color);
    if (*piece->field[5]) {
        fill(x, y, fmax(columns * number_of(piece->field[5], 100) / 100, scale), rows, color);
    }
}

/* piece NAME BYTES KIND WORDS USED LABEL: a line below the map. */
static int draw_piece_line(const struct record *piece, int y)
{
    const char *const *field = piece->field, *label = *field[6] ? field[6] : *field[1] ? field[1] : "";
    int size = UNIT(12), left = view.left + UNIT(24), first = NAMES - UNIT(24), end = view.left + view.columns;
    char used[32] = "";
    draw_piece(&(struct record){.field = {"", "", "", field[3], "", "", ""}}, view.left, y + (look.text->height - size) / 2, size, size);
    if (*field[5]) {
        snprintf(used, sizeof(used), "%s%% used", field[5]);
    }
    if (!*label) {
        draw_text_within(field[4], look.text, left, y, view.columns - UNIT(24), FAINT);
        return y + UNIT(28);
    }
    draw_text_within(label, look.text, left, y, first - UNIT(10), INK);
    draw_text(used, look.text, end - text_width(used, look.text), y, INK);
    int columns = end - left - first - UNIT(90);
    int next = draw_text_within(field[4], look.text, left + first, y, columns, MUTE) + UNIT(10);
    if (*field[6] && next < left + first + columns - UNIT(60)) {
        draw_text_within(field[1], look.text, next, y, left + first + columns - next, FAINT);
    }
    return y + UNIT(28);
}

/* map NAME BYTES and the pieces after it. Returns how many there are. */
static int draw_map(const struct job *job, int at, int *y)
{
    const struct record *pieces = &job->records[at + 1];
    int count = 0, gap = 2 * scale, least = UNIT(6), rows = UNIT(36);
    double sum = 0, large = 0;
    while (at + 1 + count < job->count && is_kind(&pieces[count], "piece")) {
        sum += atof(pieces[count++].field[2]);
    }
    double free_columns = view.columns - gap * (count - 1), left = free_columns;
    /* The smallest ones get a part that can be seen, at the cost of the others. */
    for (int i = 0; i < count; i++) {
        double wide = atof(pieces[i].field[2]) / sum * free_columns;
        left -= wide < least ? least : 0;
        large += wide < least ? 0 : atof(pieces[i].field[2]);
    }
    double x = view.left;
    for (int i = 0; i < count; i++) {
        double bytes = atof(pieces[i].field[2]), wide = bytes / sum * free_columns < least ? least : bytes / large * left;
        draw_piece(&pieces[i], lround(x), *y, lround(x + wide) - lround(x), rows);
        x += wide + gap;
    }
    *y += rows + UNIT(14);
    for (int i = 0; i < count; i++) {
        *y = draw_piece_line(&pieces[i], *y);
    }
    *y += UNIT(4);
    return count;
}

/* hop NAME STATE VALUE and the ones after it: the way to the internet. */
static int draw_way(const struct job *job, int at, int *y)
{
    const struct record *hops = &job->records[at];
    int count = 0, size = UNIT(38);
    while (at + count < job->count && is_kind(&hops[count], "hop")) {
        count++;
    }
    int step = view.columns / count, middle = *y + size / 2;
    for (int i = 0; i < count; i++) {
        const char *state = hops[i].field[2];
        int x = view.left + step * i + step / 2;
        uint32_t color = color_of(state);
        if (i > 0) {
            bool reached = strcmp(state, "unknown") && strcmp(state, "fail");
            int from = x - step + size / 2 + UNIT(8), wide = step - size - UNIT(16);
            for (int part = 0; part < (reached ? 1 : wide / UNIT(10)); part++) {
                fill(reached ? from : from + part * UNIT(10), middle - scale, reached ? wide : UNIT(5), 2 * scale, reached ? GOOD : 0x4a4a4a);
            }
        }
        fill_round(x - size / 2, *y, size, size, size / 2., mix(color, 14));
        draw_ring(x - size / 2, *y, size, size, size / 2., 2 * scale, strcmp(state, "unknown") ? color : 0x4a4a4a);
        if (strcmp(state, "unknown")) {
            draw_icon(is_bad(state) ? look.alert : look.tick, x, middle, color);
        }
        draw_middle(hops[i].field[1], look.text, x, *y + size + UNIT(16), strcmp(state, "unknown") ? INK : FAINT);
    }
    *y += size + UNIT(48);
    for (int i = 0; i < count; i++) {
        *y = *hops[i].field[3] ? draw_fact(hops[i].field[1], hops[i].field[3], is_bad(hops[i].field[2]) ? color_of(hops[i].field[2]) : INK, *y) : *y;
    }
    return count - 1;
}

/* entry NUMBER NAME STATE TEXT */
static int draw_entry(const struct record *record, int y)
{
    const char *const *field = record->field;
    int size = UNIT(26), rows = UNIT(40), text_at = y + (rows - look.text->height) / 2, left = view.left + size + UNIT(14);
    bool chosen = !strcmp(field[3], "good"), off = !strcmp(field[3], "unknown");
    int room = text_width(field[4], look.text), end = view.left + view.columns;
    fill_round(view.left, y + (rows - size) / 2, size, size, size / 2., chosen ? mix(GOOD, 14) : CHOSEN);
    draw_middle(field[1], look.small, view.left + size / 2, y + rows / 2, chosen ? GOOD : off ? FAINT : INK);
    draw_text_within(field[2], look.text, left, text_at, end - left - room - UNIT(16), off ? FAINT : INK);
    draw_text(field[4], look.text, end - room, text_at, FAINT);
    return y + rows;
}

/* group NAME COUNT STATE MEANING */
static int draw_group(const struct record *record, bool first, int y)
{
    const char *const *field = record->field;
    int left = view.left + UNIT(28);
    char count[32];
    snprintf(count, sizeof(count), atoi(field[2]) == 1 ? "once" : "%s times", field[2]);
    y += first ? 0 : UNIT(16);
    /* What does no harm has no state. */
    draw_icon(is_bad(field[3]) ? look.alert : look.fine, view.left + UNIT(9), y + look.text->height / 2, color_of(field[3]));
    int x = draw_text(field[1], look.text, left, y, INK) + UNIT(10);
    draw_text(count, look.text, x, y, FAINT);
    return draw_wrapped(field[4], look.text, left, y + look.text->height + UNIT(3), view.columns - UNIT(28), MUTE) + UNIT(2);
}

/* event WHEN STATE TITLE TEXT MEANING */
static int draw_event(const struct record *record, bool more, int y)
{
    const char *const *field = record->field;
    int size = UNIT(11), line = view.left + UNIT(116), left = line + UNIT(22), columns = view.left + view.columns - left, top = y;
    draw_text_within(field[1], look.text, view.left, y, UNIT(100), FAINT);
    y = draw_wrapped(field[3], look.text, left, y, columns, INK);
    y = *field[4] ? draw_wrapped(field[4], look.text, left, y, columns, MUTE) : y;
    y = *field[5] ? draw_wrapped(field[5], look.small, left, y + UNIT(2), columns, FAINT) : y;
    y += UNIT(18);
    if (more) {
        fill(line - scale / 2, top + look.text->height / 2, scale, y - top, 0x4a4a4a);
    }
    fill_round(line - size / 2., top + (look.text->height - size) / 2., size, size, size / 2., color_of(field[2]));
    return y;
}

static void toggle(int number)
{
    opened ^= 1u << number;
}

/* more NAME: shows or hides the raw lines after it. */
static int draw_more(const struct record *record, int number, int y)
{
    int rows = UNIT(34), inset = UNIT(10);
    const struct picture *arrow = opened >> number & 1 ? find_picture("down") : look.right;
    int columns = text_width(record->field[1], look.text) + arrow->width + UNIT(8) + 2 * inset;
    y += UNIT(4);
    if (add_item(ZONE_PAGE, view.left - inset, y, columns, rows, toggle, number)) {
        fill_round(view.left - inset, y, columns, rows, UNIT(8), CHOSEN);
    }
    draw_picture(arrow, view.left, y + (rows - arrow->height) / 2, FAINT);
    draw_text(record->field[1], look.text, view.left + arrow->width + UNIT(8), y + (rows - look.text->height) / 2, MUTE);
    return y + rows + UNIT(6);
}

/* raw NAME VALUE */
static int draw_raw(const struct record *record, int y)
{
    int first = view.columns * 45 / 100;
    if (!*record->field[2]) {
        return draw_paragraph(record->field[1], look.mono, y, MUTE) + UNIT(3);
    }
    draw_text_within(record->field[1], look.mono, view.left, y, first - UNIT(10), FAINT);
    return draw_wrapped(record->field[2], look.mono, view.left + first, y, view.columns - first, MUTE) + UNIT(3);
}

/* progress PERCENT TEXT */
static int draw_progress_of(const struct job *job, const struct record *record, int y)
{
    if (!job->running || record != find_record(job, "progress")) {
        return y;
    }
    draw_progress(number_of(record->field[1], 100) / 100., y + UNIT(8));
    return draw_paragraph(record->field[2], look.text, y + UNIT(24), MUTE) + UNIT(8);
}

static int draw_record(const struct record *record, bool first, int y)
{
    const char *kind = record->field[0], *name = record->field[1], *value = record->field[2];
    if (!strcmp(kind, "part")) {
        return draw_part(record, first, y);
    }
    if (!strcmp(kind, "line")) {
        return *name ? draw_paragraph(name, look.mono, y, MUTE) + UNIT(3) : y + UNIT(8);
    }
    if (!strcmp(kind, "hint")) {
        return draw_paragraph(name, look.small, y + UNIT(14), FAINT);
    }
    if (!strcmp(kind, "row") || !strcmp(kind, "good") || is_bad(kind)) {
        return draw_fact(name, value, is_bad(kind) ? color_of(kind) : INK, y);
    }
    return !strcmp(kind, "meter") || !strcmp(kind, "scale") ? draw_meter(record, y) :
        !strcmp(kind, "condition") ? draw_condition(record, y) : !strcmp(kind, "entry") ? draw_entry(record, y) :
        !strcmp(kind, "group") ? draw_group(record, first, y) : y;
}

int draw_displays(const struct job *job, int y)
{
    int hidden = 0;
    bool shown = true;
    for (int i = 0; i < job->count; i++) {
        const struct record *record = &job->records[i];
        if (is_kind(record, "map")) {
            i += draw_map(job, i, &y);
        } else if (is_kind(record, "hop")) {
            i += draw_way(job, i, &y);
        } else if (is_kind(record, "more")) {
            shown = opened >> hidden & 1;
            y = draw_more(record, hidden, y);
            hidden += hidden < 31;
        } else if (is_kind(record, "raw")) {
            y = shown ? draw_raw(record, y) : y;
        } else if (is_kind(record, "event")) {
            y = draw_event(record, i + 1 < job->count && is_kind(record + 1, "event"), y);
        } else if (is_kind(record, "progress")) {
            y = draw_progress_of(job, record, y);
        } else {
            y = draw_record(record, i <= 1, y);
        }
    }
    return y;
}

void close_displays(void)
{
    opened = 0;
    moving = false;
}
