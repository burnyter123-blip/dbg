#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
/* How many choices of the start page come before its checks. */
static int before_checks;

static void run_check(int number)
{
    start_module(&modules[number], NULL);
}

static void stop_check(int number)
{
    stop_module(&modules[number]);
}

void disks_changed(void)
{
    restart_module(module_named("health"));
    restart_module(module_named("disks"));
    files_disks_changed();
    clone_disks_changed();
}

void network_changed(void)
{
    restart_module(module_named("network"));
}

void tell_start_error(void)
{
    const char *error = start_error();
    if (error) {
        close_dialog();
        ask("It was not started", error, NULL, NULL, 0);
    }
}

static const struct record *summary_of(const struct module *module)
{
    for (int i = module->last.count - 1; i >= 0; i--) {
        if (!strncmp(module->last.records[i].field[0], "summary-", 8)) {
            return &module->last.records[i];
        }
    }
    return NULL;
}

/* The checks that are lines of the start page; the others have a page. */
static bool on_start(const struct module *module)
{
    return !strcmp(module->kind, "check");
}

/* It runs for the first time, or is about to. */
static bool first_run(const struct module *module)
{
    return module->last.count == 0 && (module->now.running || (module->run == 0 && starts_by(module, "auto")));
}

static bool first_checks_run(void)
{
    for (int i = 0; i < module_count; i++) {
        if (starts_by(&modules[i], "auto") && first_run(&modules[i])) {
            return true;
        }
    }
    return false;
}

void open_check(int number)
{
    struct module *module = &modules[number];
    open_page(PAGE_CHECK);
    check_now = number;
    if (starts_by(module, "open") && module->run == 0) {
        run_check(number);
    } else if (starts_by(module, "ask") && module->last.count == 0 && !module->now.running) {
        /* On its button, after the way back. */
        zone = ZONE_HEADER;
        focus[ZONE_HEADER] = 1;
    }
}

static int draw_check_line(int number, int y)
{
    const struct module *module = &modules[number];
    const struct record *summary = summary_of(module);
    bool bad = summary && (is_kind(summary, "summary-fail") || is_kind(summary, "summary-care"));
    const char *value = summary ? summary->field[1] : first_run(module) ? module->busy : module->last.failed ? "No result" : module->idle;
    return draw_row(module->words, value, bad ? color_of(summary->field[0] + 8) : summary ? MUTE : FAINT, y, open_check, number);
}

/* The areas appear one after the other; what is chosen stays the same. */
static void keep_choice(int before)
{
    if (zone == ZONE_PAGE && focus[ZONE_PAGE] >= before_checks) {
        focus[ZONE_PAGE] += before - before_checks;
    }
    before_checks = before;
}

static void draw_start(void)
{
    const struct job *score = &module_named("score")->last;
    const struct record *result = find_record(score, "score");
    bool wait = first_checks_run();
    int y = view.top + UNIT(height >= 700 * scale ? 36 : 18) - view.scroll, areas = 0;
    /* What is bad is told at once, and that all is well only at the end. */
    if (result && (!wait || (*result->field[1] && atoi(result->field[1]) < 90))) {
        y = draw_heading(result->field[3], result->field[4], y);
    } else {
        y = draw_heading("Checking this PC", "The results appear here by themselves.", y);
    }
    for (int i = 0; i < score->count; i++) {
        areas += is_kind(&score->records[i], "segment");
    }
    keep_choice(result ? areas + 1 : 0);
    if (result) {
        y = draw_score(score, wait, y);
    }
    for (int i = 0; i < module_count; i++) {
        y = on_start(&modules[i]) ? draw_check_line(i, y) : y;
    }
    view.end = y + UNIT(20);
}

static const char *check_state(const struct module *module, char *words, size_t size)
{
    if (module->now.running) {
        snprintf(words, size, "%s, %d s", module->busy, (int)(seconds() - module->now.started));
        return words;
    }
    return module->last.count ? NULL : module->last.failed ? "It ended without a result. Try it again." : module->about;
}

static void draw_check(void)
{
    struct module *module = &modules[check_now];
    /* A test that takes minutes shows how far it is. */
    bool tells = module->now.running && find_record(&module->now, "progress");
    const struct job *job = module->last.count && !tells ? &module->last : &module->now;
    bool quick = starts_by(module, "auto");
    int y = view.top + UNIT(24) - view.scroll;
    char words[200];
    const char *state = check_state(module, words, sizeof(words));
    if (state && (!module->last.count || !quick)) {
        y = draw_paragraph(state, look.text, y, FAINT) + UNIT(10);
    }
    bool score = !strcmp(module->kind, "score");
    y = score ? draw_score_page(job, y) : draw_displays(job, y);
    view.end = y + UNIT(24);
    const char *button = !*module->button ? NULL : !module->now.running ? module->button : quick ? NULL : "Stop";
    draw_header(module->title, on_start(module) || score ? open_page : NULL, button, starts_by(module, "ask") && !module->last.count && !module->now.running,
                module->now.running ? stop_check : run_check, check_now);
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
    open_page(place);
}

static enum page page_of(const struct module *module)
{
    return is_check(module) ? PAGE_CHECK : !strcmp(module->kind, "files") ? PAGE_FILES :
        !strcmp(module->kind, "clone") ? PAGE_CLONE : !strcmp(module->kind, "repair") ? PAGE_REPAIR : PAGE_PASSWORD;
}

static void open_module(int number)
{
    if (is_check(&modules[number])) {
        open_check(number);
    } else {
        open_page(page_of(&modules[number]));
    }
}

/* The modules with an entry of their own. */
static int draw_module_places(int y)
{
    for (int i = 0; i < module_count; i++) {
        const struct module *module = &modules[i];
        enum page page = page_of(module);
        if (!on_start(module) && strcmp(module->kind, "score")) {
            y = draw_place(find_picture(module->icon), module->words,
                           page == PAGE_FILES ? copy_state() : page == PAGE_CLONE ? clone_state() : module->now.running ? "Runs" : NULL,
                           page_now == page && (page != PAGE_CHECK || check_now == i), y, open_module, i);
        }
    }
    return y;
}

static bool tell_busy(void)
{
    const char *busy = busy_with();
    if (busy) {
        ask(busy, repair_runs() ? "Wait for its end." : "Wait for its end, or stop it there.", NULL, NULL, 0);
    }
    return busy != NULL;
}

static void leave(int restart)
{
    char *command[] = {restart ? "reboot" : "poweroff", NULL};
    static struct job job;
    close_dialog();
    /* The app may have started something after the question. */
    if (tell_busy()) {
        return;
    }
    leaving = true;
    start_job(&job, command);
}

static void ask_to_leave(int restart)
{
    if (!tell_busy()) {
        ask(restart ? "Restart this PC?" : "Switch off this PC?", "The rescue system ends. The PC then starts from its own disk again.",
            restart ? "Restart" : "Switch off", leave, restart);
    }
}

static void draw_side(bool with_logo)
{
    bool start = page_now == PAGE_START || (page_now == PAGE_CHECK && strcmp(modules[check_now].kind, "page"));
    int x = UNIT(22), y = UNIT(94), low = height - UNIT(height >= 700 * scale ? 126 : 112);
    fill(0, 0, side_width(), height, SIDE);
    fill(side_width() - scale, 0, scale, height, CHOSEN);
    if (with_logo) {
        draw_picture(look.header, x, UNIT(20), INK);
    }
    draw_link(x, UNIT(58));
    y = draw_place(look.house, "Start", NULL, start, y, open_place, PAGE_START);
    y = draw_module_places(y);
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
    int question_rows = (text_width(dialog.question, look.large) / inner + 1) * (look.large->height + UNIT(2));
    int rows = UNIT(126) + question_rows + UNIT(22) * (text_width(dialog.details, look.text) / inner), y = (height - rows) / 2;
    for (int i = 0; i < width * height; i++) {
        page[i] = (page[i] >> 1 & 0x7f7f7f) + 0x040404;
    }
    fill_round(x, y, columns, rows, UNIT(14), 0x1c1c1c);
    draw_ring(x, y, columns, rows, UNIT(14), scale, TRACK);
    int below = draw_wrapped(dialog.question, look.large, x + UNIT(28), y + UNIT(24), inner, INK) + UNIT(8);
    draw_wrapped(dialog.details, look.text, x + UNIT(28), below, inner, MUTE);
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

/* The tools that write to a disk run one at a time. The one that runs, if the
 * page is that of another one. */
static const struct module *running_instead(void)
{
    for (int i = 0; i < module_count; i++) {
        if (!is_check(&modules[i]) && modules[i].now.running && page_of(&modules[i]) != page_now) {
            return &modules[i];
        }
    }
    return NULL;
}

static void draw_page(void)
{
    clip(view.top, view.bottom);
    const struct module *other = page_now == PAGE_FILES || page_now == PAGE_CLONE || page_now == PAGE_REPAIR || page_now == PAGE_PASSWORD ? running_instead() : NULL;
    if (other) {
        char words[200];
        snprintf(words, sizeof(words), "%s is running. Wait for its end.", other->words);
        view.end = draw_heading("Not now", words, view.top + UNIT(28));
        draw_header("", NULL, NULL, false, NULL, 0);
        clip(0, height);
        return;
    }
    switch (page_now) {
    case PAGE_START: draw_start(); break;
    case PAGE_CHECK: draw_check(); break;
    case PAGE_FILES: draw_files(); break;
    case PAGE_CLONE: draw_clone(); break;
    case PAGE_REPAIR: draw_repair(); break;
    case PAGE_PASSWORD: draw_passwd(); break;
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
    int line = next == PAGE_START ? before_checks : 0;
    for (int i = 0; page_now == PAGE_CHECK && next == PAGE_START && i < check_now && on_start(&modules[check_now]); i++) {
        line += on_start(&modules[i]);
    }
    page_now = next;
    close_displays();
    view.scroll = 0;
    at_end = true;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = line;
    focus[ZONE_HEADER] = 0;
    if (next == PAGE_FILES) {
        open_files();
    } else if (next == PAGE_CLONE) {
        open_clone();
    } else if (next == PAGE_REPAIR) {
        open_repair();
    } else if (next == PAGE_PASSWORD) {
        open_passwd();
    }
}

void go_back(void)
{
    if (dialog.question) {
        close_dialog();
    } else if ((page_now == PAGE_FILES && files_back()) || (page_now == PAGE_CLONE && clone_back()) || (page_now == PAGE_REPAIR && repair_back()) || (page_now == PAGE_PASSWORD && passwd_back())) {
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
    return passwd_runs() ? "A password is being reset" : repair_runs() ? "Linux is being repaired" : copy_state() ? "Files are being copied" : clone_state() ? "A disk is being cloned" : NULL;
}

bool page_moves(void)
{
    return page_now == PAGE_CHECK && modules[check_now].now.running;
}

bool on_page(enum page page)
{
    return page_now == page && !dialog.question;
}
