/* Clone disk: choose the source, choose the target, look at the plan, ask, run. */
#include "interface.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static enum { SOURCE, TARGET, PLACES, SHARE, FOLDER, NAME, PLAN } step;
/* The places and folders are for an image to read, or for a new one. */
static bool for_target;
static struct job sources, targets, volumes, opening, planning;
static struct folder folder;
static char source[4600], target[4600], image_name[200];
/* everything, check, keep-size */
static bool options[3];
/* The run whose end the person has seen. */
static int seen_run;
static bool asks_to_stop;

static struct module *clone(void)
{
    return module_of("clone");
}

/* It runs, or its end was not seen yet. Either client may have started it. */
static bool shows_run(void)
{
    const struct module *module = clone();
    return module->now.running || (module->run != seen_run && (module->last.count || module->last.failed));
}

static void show_sources(void)
{
    char *command[] = {"rescue-clone", "sources", NULL};
    step = SOURCE;
    start_job(&sources, command);
}

void open_clone(void)
{
    if (step == SOURCE && !shows_run()) {
        show_sources();
    }
}

static void show_targets(void)
{
    char *command[] = {"rescue-clone", "targets", source, NULL};
    step = TARGET;
    to_top();
    start_job(&targets, command);
}

static void show_plan(void)
{
    char *command[7] = {"rescue-clone", "plan", source, target};
    char *words[] = {"everything", "check", "keep-size"};
    int count = 4;
    for (int i = 0; i < 3; i++) {
        if (options[i]) {
            command[count++] = words[i];
        }
    }
    step = PLAN;
    start_job(&planning, command);
}

static void choose_source(int number)
{
    snprintf(source, sizeof(source), "%s", sources.records[number].field[1]);
    show_targets();
}

static void choose_target(int number)
{
    snprintf(target, sizeof(target), "%s", targets.records[number].field[1]);
    memset(options, 0, sizeof(options));
    to_top();
    show_plan();
}

/* images */

static void show_places(int target_too)
{
    char *command[] = {"rescue-files", "volumes", NULL};
    for_target = target_too;
    step = PLACES;
    to_top();
    if (!for_target) {
        start_job(&volumes, command);
    }
    list_shares();
    clear_job(&opening);
}

static const struct job *volumes_to_show(void)
{
    return for_target ? &targets : &volumes;
}

static void open_volume(int number)
{
    char *command[] = {"rescue-files", "open", (char *)volumes_to_show()->records[number].field[1], NULL};
    start_job(&opening, command);
}

static void show_folder(const char *place)
{
    step = FOLDER;
    zone = ZONE_PAGE;
    open_folder(&folder, place);
}

static void choose_share(int number)
{
    show_folder(shares.records[number].field[2]);
}

static void open_share(int unused)
{
    step = SHARE;
    begin_share_form();
}

static void choose_entry(int number)
{
    const struct record *entry = folder.entries[number];
    if (is_kind(entry, "folder")) {
        enter_folder(&folder, entry->field[1]);
    } else if (!for_target) {
        snprintf(source, sizeof(source), "%s/%s", folder.path, entry->field[1]);
        show_targets();
    }
}

static void name_image(int unused)
{
    const struct record *name = find_record(&targets, "suggest");
    snprintf(image_name, sizeof(image_name), "%s", name ? name->field[1] : "disk.img");
    step = NAME;
    to_top();
}

static void choose_name(int unused)
{
    size_t length = strlen(image_name);
    if (length == 0 || strchr(image_name, '/')) {
        ask("The name cannot be used", "Write a name without a slash, for example disk.img.", NULL, NULL, 0);
        return;
    }
    bool has_end = length > 4 && !strcmp(image_name + length - 4, ".img");
    snprintf(target, sizeof(target), "%s/%s%s", folder.path, image_name, has_end ? "" : ".img");
    memset(options, 0, sizeof(options));
    to_top();
    show_plan();
}

/* the run */

static void run(int unused)
{
    char *arguments[7] = {source, target, (char *)find_record(&planning, "agree")->field[1]};
    char *words[] = {"everything", "check", "keep-size"};
    int count = 3;
    for (int i = 0; i < 3; i++) {
        if (options[i]) {
            arguments[count++] = words[i];
        }
    }
    close_dialog();
    start_module(clone(), arguments);
}

static void ask_to_run(int unused)
{
    static char question[300];
    const struct record *lost = find_record(&planning, "lost");
    snprintf(question, sizeof(question), "%s", lost->field[2]);
    ask(question, *lost->field[1] ? lost->field[1] : "The source is only read.", *lost->field[1] ? "Overwrite" : "Write", run, 0);
}

static void toggle(int option)
{
    if (!planning.running) {
        options[option] = !options[option];
        show_plan();
    }
}

static void stop_clone(int unused)
{
    close_dialog();
    asks_to_stop = false;
    stop_module(clone());
}

static void ask_to_stop(int unused)
{
    asks_to_stop = true;
    ask("Stop cloning?", "What is on the target then is not complete and cannot be used.", "Stop", stop_clone, 0);
}

static void start_again(int unused)
{
    seen_run = clone()->run;
    to_top();
    show_sources();
}

void clone_ended(void)
{
    static bool shown;
    if (asks_to_stop && !clone()->now.running) {
        asks_to_stop = false;
        close_dialog();
    }
    if (shows_run() && !shown && on_page(PAGE_CLONE)) {
        to_top();
    }
    shown = shows_run();
    const struct record *place = find_record(&opening, "place");
    if (step == PLACES && !opening.running && place) {
        show_folder(place->field[1]);
        clear_job(&opening);
    }
    folder_ended(&folder);
    if (step == SHARE && share_opened()) {
        show_places(for_target);
    }
}

void clone_disks_changed(void)
{
    if (shows_run()) {
        return;
    }
    if (step == SOURCE && sources.count) {
        show_sources();
    } else if (step == TARGET) {
        show_targets();
    } else if (step == PLACES && !for_target) {
        show_places(false);
    }
}

/* the pages */

static int draw_notes(const struct job *job, const char *kind, uint32_t color, int y)
{
    for (int i = 0; i < job->count; i++) {
        if (is_kind(&job->records[i], kind) && *job->records[i].field[1]) {
            y = draw_paragraph(job->records[i].field[1], look.text, y, color) + UNIT(6);
        }
    }
    return y;
}

static int draw_disks(const struct job *job, action *act, int y)
{
    for (int i = 0; i < job->count; i++) {
        const struct record *disk = &job->records[i];
        if (is_kind(disk, "disk")) {
            y = draw_row(disk->field[2], disk->field[3], MUTE, y, act, i);
        }
    }
    return y;
}

static void draw_sources(int y)
{
    y = draw_heading(clone()->title, "Copies all of a disk: its systems, programs and files. The source is only read. What is it?", y);
    y = draw_disks(&sources, choose_source, y);
    y = draw_row("Image file", "a raw image on a disk or a network share", MUTE, y, show_places, false);
    if (sources.running) {
        y = draw_paragraph("Looking for disks", look.text, y + UNIT(8), FAINT);
    }
    view.end = draw_notes(&sources, "note", WARN, y + UNIT(14)) + UNIT(20);
}

static void draw_targets(int y)
{
    y = draw_heading("Where to?", "All that is on the target is overwritten. Plug in a disk, and it appears here by itself.", y);
    y = draw_disks(&targets, choose_target, y);
    if (!strncmp(source, "/dev/", 5)) {
        y = draw_row("Image file", "a new file on a USB disk or a network share", MUTE, y, show_places, true);
    }
    if (targets.running) {
        y = draw_paragraph("Looking for disks", look.text, y + UNIT(8), FAINT);
    }
    view.end = draw_notes(&targets, "note", FAINT, y + UNIT(14)) + UNIT(20);
}

static void draw_places(int y)
{
    const struct job *job = volumes_to_show();
    const struct record *error = find_record(&opening, "error");
    y = draw_heading(for_target ? "Where to put the image?" : "Where is the image?",
                     for_target ? "On a USB disk or a network share." : "On a disk of this PC, a USB disk or a network share.", y);
    if (error) {
        y = draw_paragraph(error->field[1], look.text, y, BAD) + UNIT(12);
    }
    for (int i = 0; i < job->count; i++) {
        const struct record *volume = &job->records[i];
        if (is_kind(volume, "volume") && !strcmp(volume->field[4], "readable")) {
            y = draw_row(volume->field[2], volume->field[3], MUTE, y, open_volume, i);
        }
    }
    y = draw_shares(choose_share, open_share, y);
    if (opening.running || job->running) {
        y = draw_paragraph(opening.running ? "Opening the volume" : "Looking for volumes", look.text, y + UNIT(8), FAINT);
    }
    view.end = (for_target ? draw_notes(job, "note", FAINT, y + UNIT(14)) : y) + UNIT(20);
}

static void draw_folder(int y)
{
    y = draw_paragraph(for_target ? "Open the folder for the image, then go to the button at the top with Tab." : "Choose the image.",
                       look.small, y, FAINT) + UNIT(10);
    if (draw_folder_state(&folder, y)) {
        return;
    }
    for (int i = 0; i < folder.count; i++) {
        y = draw_file(folder.entries[i], NO_BOX, choose_entry, i, y);
    }
    view.end = y + UNIT(20);
}

static void draw_name(int y)
{
    y = draw_heading("Name of the image", "Nothing that is already there is overwritten.", y);
    y = draw_field("Name", image_name, sizeof(image_name), false, y);
    draw_button(ZONE_PAGE, "Continue", true, view.left + UNIT(110), y + UNIT(8), choose_name, 0);
    view.end = y + UNIT(60);
}

static int draw_option(int option, bool on, const char *words, const char *more, int y)
{
    int rows = UNIT(34), inset = UNIT(12), x = view.left - inset, columns = view.columns + 2 * inset;
    int text_at = y + (rows - look.text->height) / 2;
    if (add_item(ZONE_PAGE, x, y, columns, rows, toggle, option)) {
        fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    }
    draw_box(view.left, y + (rows - UNIT(17)) / 2, on, false);
    int next = draw_text(words, look.text, view.left + UNIT(30), text_at, INK) + UNIT(12);
    draw_text_within(more, look.text, next, text_at, view.left + view.columns - next, FAINT);
    return y + rows;
}

static void draw_plan(int y)
{
    const struct record *error = find_record(&planning, "error"), *grow = find_record(&planning, "grow");
    if (planning.running) {
        draw_heading("Plan", "Looking at both disks", y);
        return;
    }
    if (error || !find_record(&planning, "agree")) {
        y = draw_heading("This does not work", error ? error->field[1] : "The disks could not be looked at. Nothing was changed.", y);
        view.end = y + UNIT(20);
        return;
    }
    y = draw_heading("Plan", "", y);
    y = draw_notes(&planning, "lost", WARN, y) + UNIT(14);
    y = draw_displays(&planning, y) + UNIT(18);
    y = draw_steps(&planning, "do", true, y) + UNIT(4);
    if (grow) {
        y = draw_option(2, !options[2], grow->field[1], grow->field[2], y);
    }
    y = draw_option(1, options[1], "Compare afterwards", "reads both once more", y);
    y = draw_option(0, options[0], "Copy every sector", "also the unused ones; takes longer", y) + UNIT(12);
    y = draw_notes(&planning, "warning", WARN, y);
    y = draw_notes(&planning, "note", FAINT, y);
    draw_button(ZONE_PAGE, "Clone", true, view.left, y + UNIT(14), ask_to_run, 0);
    view.end = y + UNIT(74);
}

static const char *time_left(const char *seconds_left, char *words, size_t size)
{
    double left = atof(seconds_left);
    if (!*seconds_left) {
        return "";
    }
    if (left < 60) {
        return ", less than a minute left";
    }
    snprintf(words, size, left < 5400 ? ", about %.0f minutes left" : ", about %.1f hours left", left < 5400 ? left / 60 + .5 : left / 3600);
    return words;
}

/* total BYTES / done BYTES SPEED SECONDS_LEFT UNREADABLE */
static int draw_part(const struct job *job, int y)
{
    const struct record *all = find_record(job, "total"), *done = find_record(job, "done"), *now = find_record(job, "step");
    char line[200] = "", copied[32], total[32], speed[32], time[48], bad[32];
    if (all == NULL || done == NULL || find_record(job, "final")) {
        y = draw_heading(now ? now->field[1] : "Starting", find_record(job, "final") ? "This part cannot be stopped." : "The source is only read.", y);
        return y;
    }
    int length = snprintf(line, sizeof(line), "%s of %s", size_words(atof(done->field[1]), 1024, copied, sizeof(copied)),
                          size_words(atof(all->field[1]), 1024, total, sizeof(total)));
    if (atof(done->field[2]) > 0) {
        length += snprintf(line + length, sizeof(line) - length, ", %s per second%s", size_words(atof(done->field[2]), 1024, speed, sizeof(speed)),
                           time_left(done->field[3], time, sizeof(time)));
    }
    y = draw_heading(now->field[1], line, y);
    draw_progress(atof(done->field[1]) / fmax(atof(all->field[1]), 1), y);
    y += UNIT(24);
    if (atof(done->field[4]) > 0) {
        snprintf(line, sizeof(line), "%s could not be read so far.", size_words(atof(done->field[4]), 1024, bad, sizeof(bad)));
        y = draw_paragraph(line, look.text, y, WARN) + UNIT(6);
    }
    return y;
}

static int draw_bad(const struct job *job, int y)
{
    char line[200], words[32];
    for (int i = 0; i < job->count; i++) {
        const struct record *bad = &job->records[i];
        if (is_kind(bad, "bad")) {
            snprintf(line, sizeof(line), "%s in %s %s", size_words(atof(bad->field[3]), 1024, words, sizeof(words)), bad->field[2],
                     strcmp(bad->field[2], "1") ? "places" : "place");
            y = draw_fact(bad->field[1], line, WARN, y);
        }
    }
    return y;
}

static void draw_run(int y)
{
    const struct job *job = job_of(clone());
    const struct record *ready = find_record(job, "ready"), *error = find_record(job, "error"), *incomplete = find_record(job, "incomplete");
    if (job->running) {
        y = draw_part(job, y) + UNIT(6);
    } else if (ready) {
        y = draw_heading(ready->field[1], "", y);
    } else {
        y = draw_heading(incomplete ? "The clone is not complete" : "Nothing was cloned", error ? error->field[1] : "It ended in the middle. Start it again.", y);
    }
    y = draw_steps(job, "step", false, y) + UNIT(8);
    y = draw_bad(job, y);
    y = draw_notes(job, "incomplete", BAD, y);
    y = draw_notes(job, "warning", WARN, y);
    y = draw_notes(job, "note", MUTE, y);
    if (!job->running) {
        draw_button(ZONE_PAGE, "Done", true, view.left, y + UNIT(14), start_again, 0);
    } else if (!find_record(job, "final")) {
        draw_button(ZONE_PAGE, "Stop", false, view.left, y + UNIT(14), ask_to_stop, 0);
    }
    view.end = y + UNIT(70);
}

static void back_button(int unused)
{
    clone_back();
}

void draw_clone(void)
{
    int y = view.top + UNIT(28) - view.scroll;
    view.end = y;
    if (shows_run()) {
        draw_run(y);
        draw_header(clone()->words, NULL, NULL, false, NULL, 0);
        return;
    }
    switch (step) {
    case SOURCE: draw_sources(y); break;
    case TARGET: draw_targets(y); break;
    case PLACES: draw_places(y); break;
    case SHARE: draw_share_form(y); break;
    case FOLDER: draw_folder(y - UNIT(8)); break;
    case NAME: draw_name(y); break;
    case PLAN: draw_plan(y); break;
    }
    const char *inner = folder.path + strlen(folder.top);
    draw_header(step == SOURCE ? "" : step == FOLDER && *inner ? inner : clone()->words, step == SOURCE ? NULL : back_button,
                step == FOLDER && for_target ? "Put it here" : NULL, true, name_image, 0);
}

/* One step back; false if there is none. */
bool clone_back(void)
{
    if (shows_run() || step == SOURCE) {
        return false;
    }
    if (step == FOLDER && leave_folder(&folder)) {
        return true;
    }
    bool image = strncmp(step == PLAN ? target : source, "/dev/", 5) != 0;
    to_top();
    if (step == PLAN && !image) {
        show_targets();
    } else if (step == PLAN) {
        step = NAME;
    } else if (step == NAME) {
        step = FOLDER;
    } else if (step == FOLDER || step == SHARE) {
        show_places(for_target);
    } else if (step == PLACES && for_target) {
        show_targets();
    } else if (step == TARGET && image) {
        show_places(false);
    } else {
        show_sources();
    }
    return true;
}

const char *clone_state(void)
{
    static char words[16];
    const struct job *job = &clone()->now;
    const struct record *all = find_record(job, "total"), *done = find_record(job, "done");
    if (!job->running) {
        return NULL;
    }
    double total = all ? atof(all->field[1]) : 0;
    snprintf(words, sizeof(words), "%.0f%%", total > 0 && done ? fmin(100 * atof(done->field[1]) / total, 100) : 0);
    return words;
}
