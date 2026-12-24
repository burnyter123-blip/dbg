#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The checks of the script "rescue". Those that are quick run by themselves. */
static struct check {
    const char *word, *name, *title, *button;
    bool quick;
    const char *unknown;
    struct job now, last;
    bool again;
} checks[] = {
    {"pc", "This PC", "This PC", "Check again", true, ""},
    {"health", "Disk health", "Disk health", "Check again", true, ""},
    {"disks", "Disks", "Disks", "Check again", true, ""},
    {"network", "Network", "Network", "Check again", true, ""},
    {"speed", "Disk speed", "Disk speed", "Measure", false, "Not measured"},
    {"memory", "Memory", "Memory", "Test", false, "Not tested"},
    {"starts", "Start entries", "What this PC starts", "Check again", true, ""},
    {"messages", "Messages", "Messages of the hardware", "Check again", true, ""},
    {"crashes", "", "Why did Windows crash", "Look again", false, ""},
};
enum { CHECK_HEALTH = 1, CHECK_DISKS, CHECK_NETWORK, CHECK_SPEED, CHECK_MEMORY, CHECK_CRASHES = 8, CHECKS };

static enum page page_now = PAGE_START;
static int check_now;
/* The log shows its end until the person scrolls up. */
static bool at_end = true;
static struct {
    const char *question, *yes;
    char details[400];
    action *act;
    int argument, zone_before;
} dialog;
static bool leaving;

static void run_check(int number)
{
    struct check *check = &checks[number];
    char *command[] = {"rescue", "fields", (char *)check->word, NULL};
    if (check->now.running) {
        check->again = true;
    } else {
        start_job(&check->now, command);
    }
}

void start_checks(void)
{
    for (int i = 0; i < CHECKS; i++) {
        if (checks[i].quick) {
            run_check(i);
        }
    }
}

void disks_changed(void)
{
    run_check(CHECK_HEALTH);
    run_check(CHECK_DISKS);
    files_disks_changed();
}

void network_changed(void)
{
    run_check(CHECK_NETWORK);
}

void checks_ended(void)
{
    for (int i = 0; i < CHECKS; i++) {
        struct check *check = &checks[i];
        if (check->now.count == 0 || check->now.running) {
            continue;
        }
        clear_job(&check->last);
        check->last = check->now;
        check->now = (struct job){0};
        if (check->again) {
            check->again = false;
            run_check(i);
        }
    }
}

static const struct record *summary_of(const struct check *check)
{
    for (int i = check->last.count - 1; i >= 0; i--) {
        if (!strncmp(check->last.records[i].field[0], "summary-", 8)) {
            return &check->last.records[i];
        }
    }
    return NULL;
}

static uint32_t color_of(const char *kind)
{
    return !strcmp(kind, "fail") ? BAD : !strcmp(kind, "care") ? WARN : INK;
}

/* The worst result of the quick checks, or NULL if none is bad. */
static const struct record *worst_summary(void)
{
    const struct record *worst = NULL;
    for (int i = 0; i < CHECKS; i++) {
        const struct record *summary = *checks[i].name ? summary_of(&checks[i]) : NULL;
        if (summary && is_kind(summary, "summary-fail")) {
            return summary;
        }
        if (summary && is_kind(summary, "summary-care") && worst == NULL) {
            worst = summary;
        }
    }
    return worst;
}

static bool first_checks_run(void)
{
    for (int i = 0; i < CHECKS; i++) {
        if (checks[i].quick && checks[i].last.count == 0 && checks[i].now.running) {
            return true;
        }
    }
    return false;
}

static void open_check(int number)
{
    open_page(PAGE_CHECK);
    check_now = number;
    if (number == CHECK_CRASHES && checks[number].last.count == 0) {
        run_check(number);
    } else if (!checks[number].quick && checks[number].last.count == 0 && !checks[number].now.running) {
        /* On its button, after the way back. */
        zone = ZONE_HEADER;
        focus[ZONE_HEADER] = 1;
    }
}

static void draw_start(void)
{
    const struct record *worst = worst_summary();
    int y = view.top + UNIT(height >= 700 * scale ? 44 : 18) - view.scroll;
    if (worst) {
        y = draw_heading(worst->field[1], worst->field[2], y);
    } else if (first_checks_run()) {
        y = draw_heading("Checking this PC", "The results appear here by themselves.", y);
    } else {
        y = draw_heading("No problems found", "The quick checks of this PC found nothing wrong.", y);
    }
    for (int i = 0; i < CHECK_CRASHES; i++) {
        const struct record *summary = summary_of(&checks[i]);
        const char *value = checks[i].now.running && !summary ? "Checking" : summary ? summary->field[1] : checks[i].unknown;
        uint32_t color = summary ? color_of(summary->field[0] + 8) : FAINT;
        y = draw_row(checks[i].name, value, color == INK ? MUTE : color, y, open_check, i);
    }
    view.end = y + UNIT(20);
}

static int draw_record(const struct record *record, bool first, int y)
{
    const char *kind = record->field[0], *name = record->field[1], *value = record->field[2];
    if (!strcmp(kind, "part")) {
        int x = draw_text(name, look.text, view.left, y += first ? 0 : UNIT(16), INK) + UNIT(10);
        draw_text_within(value, look.text, x, y, view.left + view.columns - x, FAINT);
        return y + UNIT(28);
    }
    if (!strcmp(kind, "line")) {
        return *name ? draw_paragraph(name, look.mono, y, MUTE) + UNIT(3) : y + UNIT(8);
    }
    if (!strcmp(kind, "hint")) {
        return draw_paragraph(name, look.small, y + UNIT(14), FAINT);
    }
    if (!strcmp(kind, "row") || !strcmp(kind, "good") || !strcmp(kind, "care") || !strcmp(kind, "fail")) {
        return draw_fact(name, value, color_of(kind), y);
    }
    return y;
}

static const char *check_state(const struct check *check, char *words, size_t size)
{
    if (check->now.running) {
        const char *what = check_now == CHECK_MEMORY ? "Testing a part of the memory" : check_now == CHECK_SPEED ? "Measuring" :
            check_now == CHECK_CRASHES ? "Reading the log of Windows" : "Checking";
        snprintf(words, size, "%s, %d s", what, (int)(seconds() - check->now.started));
        return words;
    }
    if (check->last.count) {
        return NULL;
    }
    return check_now == CHECK_MEMORY ? "Tests up to 1 GB of the memory, which takes some minutes. The full test is in the start menu of the dongle."
        : check_now == CHECK_SPEED ? "Reads from each disk for a few seconds. Nothing is written." : "";
}

static void draw_check(void)
{
    struct check *check = &checks[check_now];
    const struct job *job = check->last.count ? &check->last : &check->now;
    int y = view.top + UNIT(24) - view.scroll;
    char words[100];
    const char *state = check_state(check, words, sizeof(words));
    if (state && (!check->last.count || !check->quick)) {
        y = draw_paragraph(state, look.text, y, FAINT) + UNIT(10);
    }
    for (int i = 0; i < job->count; i++) {
        y = draw_record(&job->records[i], i <= 1, y);
    }
    view.end = y + UNIT(24);
    draw_header(check->title, check_now == CHECK_CRASHES ? NULL : open_page, check->now.running ? NULL : check->button,
                !check->quick && !check->last.count, run_check, check_now);
}

static void draw_activity(void)
{
    int rows = look.mono->height + UNIT(4), lines = log_lines(), top = view.top + UNIT(20);
    int most = lines * rows + UNIT(40) - (view.bottom - view.top);
    if (at_end) {
        view.scroll = most > 0 ? most : 0;
    }
    at_end = view.scroll >= most;
    for (int i = 0; i < lines; i++) {
        int y = top + i * rows - view.scroll;
        if (y > view.top - rows && y < view.bottom) {
            draw_text_within(log_line(i), look.mono, view.left, y, view.columns, MUTE);
        }
    }
    if (lines == 0) {
        draw_paragraph("Nothing has happened yet.", look.text, top, FAINT);
    }
    view.end = top + lines * rows + UNIT(20) - view.scroll;
}

void draw_header(const char *title, action *back, const char *button, bool main, action *act, int argument)
{
    int rows = UNIT(56), left = view.left, text_at = (rows - look.text->height) / 2;
    int right = width - UNIT(24);
    clip(0, height);
    if (back) {
        int size = UNIT(34), x = left - UNIT(8);
        if (add_item(ZONE_HEADER, x, (rows - size) / 2, size, size, back, PAGE_START)) {
            fill_round(x, (rows - size) / 2, size, size, UNIT(8), CHOSEN);
        }
        draw_picture(look.left, x + UNIT(8), (rows - look.left->height) / 2, MUTE);
        left += UNIT(36);
    }
    if (button) {
        right -= button_width(button);
        draw_button(ZONE_HEADER, button, main, right, UNIT(11), act, argument);
    }
    draw_text_within(title, look.text, left, text_at, right - left - UNIT(16), INK);
}

/* The side: where to go, and whether the app is connected. */
static void draw_link(int x, int y)
{
    static const char *words[] = {"Dongle not connected", "Waiting for the app", "The app is connected"};
    int size = UNIT(7);
    fill_round(x, y + (look.small->height - size) / 2, size, size, size / 2.0, agent_link == LINK_CONNECTED ? GOOD : FAINT);
    draw_text(words[agent_link], look.small, x + UNIT(15), y, agent_link == LINK_CONNECTED ? INK : FAINT);
}

static int side_width(void)
{
    return UNIT(width >= 1100 * scale ? 240 : 216);
}

static int draw_place(const struct picture *icon, const char *words, const char *more, bool here, int y, action *act, int argument)
{
    int rows = UNIT(height >= 700 * scale ? 36 : 32), x = UNIT(12), columns = side_width() - 2 * x;
    bool chosen = add_item(ZONE_SIDE, x, y, columns, rows, act, argument);
    if (here) {
        fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    }
    if (chosen) {
        draw_ring(x, y, columns, rows, UNIT(8), 1.5 * scale, FAINT);
    }
    draw_picture(icon, x + UNIT(10), y + (rows - icon->height) / 2, here ? INK : MUTE);
    draw_text(words, look.text, x + UNIT(40), y + (rows - look.text->height) / 2, INK);
    if (more) {
        draw_text(more, look.small, x + columns - UNIT(12) - text_width(more, look.small), y + (rows - look.small->height) / 2, FAINT);
    }
    return y + rows + UNIT(2);
}

static void open_place(int place)
{
    if (place == PAGE_CHECK) {
        open_check(CHECK_CRASHES);
    } else {
        open_page(place);
    }
}

static void leave(int restart)
{
    char *command[] = {restart ? "reboot" : "poweroff", NULL};
    static struct job job;
    close_dialog();
    leaving = true;
    start_job(&job, command);
}

static void ask_to_leave(int restart)
{
    const char *busy = busy_with();
    if (busy) {
        ask(busy, "Wait for its end, or stop it there.", NULL, NULL, 0);
    } else {
        ask(restart ? "Restart this PC?" : "Switch off this PC?", "The rescue system ends. The PC then starts from its own disk again.",
            restart ? "Restart" : "Switch off", leave, restart);
    }
}

static void draw_side(bool with_logo)
{
    bool crashes = page_now == PAGE_CHECK && check_now == CHECK_CRASHES;
    int x = UNIT(22), y = UNIT(94), low = height - UNIT(height >= 700 * scale ? 126 : 112);
    fill(0, 0, side_width(), height, SIDE);
    fill(side_width() - scale, 0, scale, height, CHOSEN);
    if (with_logo) {
        draw_picture(look.header, x, UNIT(20), INK);
    }
    draw_link(x, UNIT(58));
    y = draw_place(look.house, "Start", NULL, page_now == PAGE_START || (page_now == PAGE_CHECK && !crashes), y, open_place, PAGE_START);
    y = draw_place(look.folder, "Rescue files", copy_state(), page_now == PAGE_FILES, y, open_place, PAGE_FILES);
    y = draw_place(look.windows, "Windows crashes", NULL, crashes, y, open_place, PAGE_CHECK);
    y = draw_place(look.repair, "Repair Linux", repair_runs() ? "Runs" : NULL, page_now == PAGE_REPAIR, y, open_place, PAGE_REPAIR);
    draw_place(look.activity, "Activity", NULL, page_now == PAGE_ACTIVITY, y, open_place, PAGE_ACTIVITY);
    low = draw_place(look.terminal, "Command line", NULL, false, low, show_text_screen, 3);
    low = draw_place(look.restart, "Restart", NULL, false, low, ask_to_leave, 1);
    draw_place(look.power, "Switch off", NULL, false, low, ask_to_leave, 0);
}

/* What the agent did last, on every page. */
static void draw_strip(void)
{
    int rows = UNIT(40), y = height - rows, x = side_width();
    const char *line = last_action();
    clip(0, height);
    fill(x, y, width - x, rows, PAGE);
    fill(x, y, width - x, scale, CHOSEN);
    int next = draw_text("Through the dongle", look.small, x + UNIT(24), y + (rows - look.small->height) / 2, FAINT) + UNIT(12);
    draw_text_within(line ? line : "nothing yet", look.small, next, y + (rows - look.small->height) / 2, width - next - UNIT(24),
                     line ? INK : FAINT);
}

static void close_it(int unused)
{
    close_dialog();
}

static void draw_dialog(void)
{
    int columns = UNIT(440), inner = columns - UNIT(56), x = (width - columns) / 2;
    int rows = UNIT(150) + UNIT(22) * (text_width(dialog.details, look.text) / inner), y = (height - rows) / 2;
    for (int i = 0; i < width * height; i++) {
        page[i] = (page[i] >> 1 & 0x7f7f7f) + 0x040404;
    }
    fill_round(x, y, columns, rows, UNIT(14), 0x1c1c1c);
    draw_ring(x, y, columns, rows, UNIT(14), scale, TRACK);
    draw_text_within(dialog.question, look.large, x + UNIT(28), y + UNIT(24), inner, INK);
    draw_wrapped(dialog.details, look.text, x + UNIT(28), y + UNIT(56), inner, MUTE);
    const char *no = dialog.yes ? "Cancel" : "Close";
    int right = x + columns - UNIT(24), at = y + rows - UNIT(54);
    int yes_at = dialog.yes ? right - button_width(dialog.yes) : right;
    draw_button(ZONE_DIALOG, no, false, yes_at - (dialog.yes ? UNIT(12) : 0) - button_width(no), at, close_it, 0);
    if (dialog.yes) {
        draw_button(ZONE_DIALOG, dialog.yes, true, yes_at, at, dialog.act, dialog.argument);
    }
}

static void lay_out(void)
{
    int side = side_width(), room = width - side - 2 * UNIT(28), most = UNIT(720);
    view.columns = room < most ? room : most;
    view.left = side + (width - side - view.columns) / 2;
    view.top = UNIT(56);
    view.bottom = height - UNIT(40);
}

static void draw_page(void)
{
    clip(view.top, view.bottom);
    switch (page_now) {
    case PAGE_START: draw_start(); break;
    case PAGE_CHECK: draw_check(); break;
    case PAGE_FILES: draw_files(); break;
    case PAGE_REPAIR: draw_repair(); break;
    case PAGE_ACTIVITY: draw_activity(); draw_header("Activity", NULL, NULL, false, NULL, 0); break;
    }
    clip(0, height);
}

void draw_everything(bool with_logo)
{
    clip(0, height);
    if (leaving) {
        fill(0, 0, width, height, PAGE);
        draw_centered("Ending the rescue system", look.large, height / 2, INK);
        return;
    }
    /* Once more if the choice has moved out of sight. */
    for (int i = 0; i < 3; i++) {
        begin_items();
        fill(0, 0, width, height, PAGE);
        draw_side(with_logo);
        lay_out();
        draw_page();
        draw_strip();
        if (dialog.question) {
            draw_dialog();
        }
        if (!end_items()) {
            break;
        }
    }
}

void open_page(int next)
{
    /* Back on the start page, the line that was opened is chosen again. */
    int line = page_now == PAGE_CHECK && next == PAGE_START && check_now < CHECK_CRASHES ? check_now : 0;
    page_now = next;
    view.scroll = 0;
    at_end = true;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = line;
    focus[ZONE_HEADER] = 0;
    if (next == PAGE_FILES) {
        open_files();
    } else if (next == PAGE_REPAIR) {
        open_repair();
    }
}

void go_back(void)
{
    if (dialog.question) {
        close_dialog();
    } else if ((page_now == PAGE_FILES && files_back()) || (page_now == PAGE_REPAIR && repair_back())) {
        return;
    } else if (page_now != PAGE_START) {
        open_page(PAGE_START);
    }
}

void ask(const char *question, const char *details, const char *yes, action *act, int argument)
{
    dialog.question = question;
    snprintf(dialog.details, sizeof(dialog.details), "%s", details);
    dialog.yes = yes;
    dialog.act = act;
    dialog.argument = argument;
    dialog.zone_before = zone;
    zone = ZONE_DIALOG;
    focus[ZONE_DIALOG] = 0;
}

void close_dialog(void)
{
    if (dialog.question) {
        dialog.question = NULL;
        zone = dialog.zone_before;
    }
}

const char *busy_with(void)
{
    return repair_runs() ? "Linux is being repaired" : copy_state() ? "Files are being copied" : NULL;
}

bool page_moves(void)
{
    return page_now == PAGE_CHECK && checks[check_now].now.running;
}

bool on_files_page(void)
{
    return page_now == PAGE_FILES && !dialog.question;
}
