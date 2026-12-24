/* Rescue files: choose a volume, tick folders, choose a target, copy. */
#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static enum { VOLUMES, BROWSE, TARGETS, SHARE } step;
static struct job volumes, opening, targets;
static struct folder folder;
static int chosen_volume;
static char source[256], target_name[256];
static char **ticked;
static int ticked_count;
static bool asks_to_stop;
/* The copy whose end the person has seen. */
static int seen_run;

/* It runs, or its end was not seen yet. Either client may have started it. */
static bool shows_copy(void)
{
    const struct module *module = module_of("files");
    return module->now.running || (module->run != seen_run && (module->last.count || module->last.failed));
}

static void open_volumes(void)
{
    char *command[] = {"rescue-files", "volumes", NULL};
    step = VOLUMES;
    start_job(&volumes, command);
}

void open_files(void)
{
    if (step == VOLUMES && !shows_copy()) {
        open_volumes();
    }
}

static void forget_ticks(void)
{
    while (ticked_count) {
        free(ticked[--ticked_count]);
    }
}

static void open_volume(int number)
{
    snprintf(source, sizeof(source), "%s", volumes.records[number].field[1]);
    char *command[] = {"rescue-files", "open", source, NULL};
    chosen_volume = number;
    start_job(&opening, command);
}

static void show_targets(int unused);

void files_ended(void)
{
    static bool shown;
    if (asks_to_stop && !module_of("files")->now.running) {
        asks_to_stop = false;
        close_dialog();
    }
    if (shows_copy() && !shown && on_page(PAGE_FILES)) {
        to_top();
    }
    shown = shows_copy();
    const struct record *place = find_record(&opening, "place");
    if (!opening.running && place) {
        forget_ticks();
        step = BROWSE;
        open_folder(&folder, place->field[1]);
        clear_job(&opening);
    }
    folder_ended(&folder);
    if (step == SHARE && share_opened()) {
        show_targets(0);
    }
}

static int find_tick(const char *full)
{
    for (int i = 0; i < ticked_count; i++) {
        size_t length = strlen(ticked[i]);
        if (!strncmp(ticked[i], full, length) && (full[length] == 0 || full[length] == '/')) {
            return i;
        }
    }
    return -1;
}

static void remove_tick(int number)
{
    free(ticked[number]);
    ticked[number] = ticked[--ticked_count];
}

static void toggle(int number)
{
    char full[sizeof(folder.path) + 256];
    snprintf(full, sizeof(full), "%s/%s", folder.path, folder.entries[number]->field[1]);
    int tick = find_tick(full);
    if (tick >= 0) {
        /* What lies in a ticked folder goes with it. */
        if (!strcmp(ticked[tick], full)) {
            remove_tick(tick);
        }
        return;
    }
    size_t length = strlen(full);
    for (int i = ticked_count - 1; i >= 0; i--) {
        if (!strncmp(ticked[i], full, length) && ticked[i][length] == '/') {
            remove_tick(i);
        }
    }
    ticked = realloc(ticked, (ticked_count + 1) * sizeof(*ticked));
    ticked[ticked_count++] = strdup(full);
}

static void choose_entry(int number)
{
    bool on_box = clicked_at >= 0 && clicked_at < UNIT(44);
    if (!is_kind(folder.entries[number], "folder") || on_box) {
        toggle(number);
        return;
    }
    enter_folder(&folder, folder.entries[number]->field[1]);
}

static void show_targets(int unused)
{
    char *command[] = {"rescue-files", "targets", source, NULL};
    step = TARGETS;
    to_top();
    start_job(&targets, command);
    list_shares();
}

static void copy_now(int unused)
{
    char **arguments = calloc(ticked_count + 3, sizeof(*arguments));
    arguments[0] = source;
    arguments[1] = target_name;
    for (int i = 0; i < ticked_count; i++) {
        arguments[2 + i] = ticked[i];
    }
    close_dialog();
    start_module(module_of("files"), arguments);
    free(arguments);
}

static void ask_to_copy(const char *device, const char *name)
{
    static char question[320];
    snprintf(target_name, sizeof(target_name), "%s", device);
    snprintf(question, sizeof(question), "Copy to %s?", name);
    ask(question, "Everything goes into a new folder there, \u201cRescued files\u201d. What is already on it stays as it is.", "Copy", copy_now, 0);
}

static void choose_target(int number)
{
    ask_to_copy(targets.records[number].field[1], targets.records[number].field[2]);
}

static void choose_share(int number)
{
    ask_to_copy(shares.records[number].field[1], shares.records[number].field[1]);
}

static void open_share(int unused)
{
    step = SHARE;
    begin_share_form();
}

static void stop_copy(int unused)
{
    close_dialog();
    asks_to_stop = false;
    stop_module(module_of("files"));
}

static void ask_to_stop(int unused)
{
    asks_to_stop = true;
    ask("Stop copying?", "What has been copied stays on the target.", "Stop", stop_copy, 0);
}

static void start_again(int unused)
{
    seen_run = module_of("files")->run;
    forget_ticks();
    view.scroll = 0;
    open_volumes();
}

static void choose_other_target(int unused)
{
    seen_run = module_of("files")->run;
    show_targets(0);
}

static void draw_volumes(int y)
{
    y = draw_heading(module_of("files")->title, module_of("files")->about, y);
    const struct record *error = find_record(&opening, "error");
    if (opening.running) {
        draw_paragraph("Opening the volume", look.text, y, FAINT);
        return;
    }
    if (error) {
        y = draw_paragraph(error->field[1], look.text, y, BAD) + UNIT(12);
    }
    int found = 0;
    for (int i = 0; i < volumes.count; i++) {
        const struct record *volume = &volumes.records[i];
        if (is_kind(volume, "volume") && !strcmp(volume->field[4], "readable")) {
            y = draw_row(volume->field[2], volume->field[3], MUTE, y, open_volume, i);
            found++;
        }
    }
    if (volumes.running || found == 0) {
        y = draw_paragraph(volumes.running ? "Looking for volumes" : "No volume can be read here.", look.text, y, FAINT);
    }
    for (int i = 0; i < volumes.count; i++) {
        const struct record *volume = &volumes.records[i];
        if (is_kind(volume, "volume") && !strcmp(volume->field[4], "locked")) {
            y = draw_fact(volume->field[2], "locked, so its files cannot be read here", FAINT, y + UNIT(8));
        }
    }
    view.end = y + UNIT(20);
}

static enum tick tick_of(const struct record *entry)
{
    char full[sizeof(folder.path) + 256];
    snprintf(full, sizeof(full), "%s/%s", folder.path, entry->field[1]);
    int tick = find_tick(full);
    return tick < 0 ? NOT_TICKED : strcmp(ticked[tick], full) ? TICKED_ABOVE : TICKED;
}

static void draw_browse(int y)
{
    y = draw_paragraph("Enter opens a folder, Space ticks it, Tab goes to the button at the top.", look.small, y, FAINT) + UNIT(10);
    if (draw_folder_state(&folder, y)) {
        return;
    }
    for (int i = 0; i < folder.count; i++) {
        y = draw_file(folder.entries[i], tick_of(folder.entries[i]), choose_entry, i, y);
    }
    view.end = y + UNIT(20);
}

static void draw_targets(int y)
{
    y = draw_heading("Where to?", "Plug in a USB disk. It appears here by itself. Disks of this PC and the dongle are never offered.", y);
    for (int i = 0; i < targets.count; i++) {
        if (is_kind(&targets.records[i], "volume")) {
            y = draw_row(targets.records[i].field[2], targets.records[i].field[3], MUTE, y, choose_target, i);
        }
    }
    y = draw_shares(choose_share, open_share, y);
    view.end = y + UNIT(20);
}

/* The path without the place where the volume is mounted. */
static const char *path_in_volume(const char *full)
{
    const char *mounted = "/run/rescue/", *inner = strncmp(full, mounted, strlen(mounted)) ? NULL : strchr(full + strlen(mounted), '/');
    return inner ? inner : full;
}

static const char *copy_time(const struct job *job, double part, char *words, size_t size)
{
    double took = seconds() - job->started, left = part > .01 ? took / part - took : -1;
    if (left < 0 || took < 5) {
        return "";
    }
    if (left < 60) {
        return ", less than a minute left";
    }
    snprintf(words, size, left < 5400 ? ", about %.0f minutes left" : ", about %.1f hours left", left < 5400 ? left / 60 + .5 : left / 3600);
    return words;
}

static int draw_skipped(const struct job *job, int y)
{
    int count = 0;
    for (int i = 0; i < job->count; i++) {
        const struct record *file = &job->records[i];
        if (!is_kind(file, "skipped")) {
            continue;
        }
        if (count++ == 0) {
            y = draw_paragraph("Left out", look.text, y + UNIT(20), WARN) + UNIT(4);
        }
        if (y > view.top - UNIT(60) && y < view.bottom) {
            draw_text_within(path_in_volume(file->field[1]), look.text, view.left, y, view.columns, INK);
            draw_text_within(file->field[2], look.small, view.left, y + UNIT(22), view.columns, FAINT);
        }
        y += UNIT(50);
    }
    return y;
}

static void draw_running_copy(const struct job *job, int y)
{
    const struct record *all = find_record(job, "total"), *done = find_record(job, "done");
    double bytes = done ? atof(done->field[1]) : 0, total = all ? atof(all->field[1]) : 0;
    double part = total > 0 ? bytes / total : 0;
    char now[32], end[32], time[48], line[160];
    if (find_record(job, "writing")) {
        y = draw_heading("Saving", "The last files go to the target. Keep it plugged in.", y);
        part = 1;
    } else if (all == NULL) {
        y = draw_heading("Counting the files", "Large folders take a while.", y);
    } else {
        snprintf(line, sizeof(line), "%s of %s%s", size_words(bytes, 1000, now, sizeof(now)), size_words(total, 1000, end, sizeof(end)),
                 copy_time(job, part, time, sizeof(time)));
        y = draw_heading("Copying", line, y);
    }
    draw_progress(part, y);
    draw_text_within(done ? path_in_volume(done->field[3]) : "", look.small, view.left, y + UNIT(18), view.columns, FAINT);
    draw_button(ZONE_PAGE, "Stop", false, view.left, y + UNIT(52), ask_to_stop, 0);
    view.end = draw_skipped(job, y + UNIT(90)) + UNIT(20);
}

static void draw_copy(int y)
{
    const struct job *job = job_of(module_of("files"));
    if (job->running) {
        draw_running_copy(job, y);
        return;
    }
    const struct record *error = find_record(job, "error"), *place = find_record(job, "folder");
    const struct record *finished = find_record(job, "finished"), *stopped = find_record(job, "stopped");
    const struct record *end = finished ? finished : stopped;
    char line[400], words[100];
    if (error || end == NULL) {
        y = draw_heading("The copy did not finish", error ? error->field[1] : "It ended in the middle. Copy the files again.", y);
    } else if (!strcmp(end->field[1], "0")) {
        y = draw_heading("Nothing was copied", stopped ? "The copy was stopped before the first file was finished." : "None of the files could be read.", y);
    } else {
        snprintf(words, sizeof(words), "%s file%s copied", end->field[1], strcmp(end->field[1], "1") ? "s" : "");
        snprintf(line, sizeof(line), "%sThey are in the folder \u201c%s\u201d%s.", stopped ? "The copy was stopped. " : "",
                 place ? place->field[1] : "", place && strncmp(place->field[2], "/dev/", 5) ? " on the share" : ". You can unplug the disk now");
        y = draw_heading(words, line, y);
    }
    /* Only for what was chosen here; the app has its own choice. */
    bool again = error && ticked_count;
    int x = draw_button(ZONE_PAGE, again ? "Other target" : "Done", true, view.left, y, again ? choose_other_target : start_again, 0);
    if (again) {
        draw_button(ZONE_PAGE, "Cancel", false, x + UNIT(12), y, start_again, 0);
    }
    view.end = draw_skipped(job, y + UNIT(34)) + UNIT(20);
}

static void back_button(int unused)
{
    files_back();
}

void draw_files(void)
{
    int y = view.top + UNIT(28) - view.scroll;
    char title[256], button[64];
    const char *inner = folder.path + strlen(folder.top);
    snprintf(button, sizeof(button), "Copy %d", ticked_count);
    view.end = y;
    if (shows_copy()) {
        draw_copy(y);
        draw_header(module_of("files")->words, NULL, NULL, false, NULL, 0);
        return;
    }
    switch (step) {
    case VOLUMES: draw_volumes(y); break;
    case BROWSE: draw_browse(y - UNIT(8)); break;
    case TARGETS: draw_targets(y); break;
    case SHARE: draw_share_form(y); break;
    }
    snprintf(title, sizeof(title), "%.60s%.180s", volumes.count > chosen_volume ? volumes.records[chosen_volume].field[2] : "",
             strlen(inner) > 170 ? inner + strlen(inner) - 170 : inner);
    draw_header(step == BROWSE ? title : step == VOLUMES ? "" : module_of("files")->words, step == VOLUMES ? NULL : back_button,
                step == BROWSE && ticked_count ? button : NULL, true, show_targets, 0);
}

/* One step back; false if there is none. */
bool files_back(void)
{
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
    view.scroll = 0;
    if (shows_copy()) {
        return false;
    } else if (step == BROWSE && leave_folder(&folder)) {
        return true;
    } else if (step == BROWSE) {
        forget_ticks();
        open_volumes();
    } else if (step == TARGETS) {
        step = BROWSE;
    } else if (step == SHARE) {
        show_targets(0);
    } else {
        return false;
    }
    return true;
}

bool files_key(enum key key)
{
    if (shows_copy() || step != BROWSE || key != SPACE || zone != ZONE_PAGE || focus[ZONE_PAGE] >= folder.count) {
        return false;
    }
    toggle(focus[ZONE_PAGE]);
    return true;
}

void files_disks_changed(void)
{
    if (shows_copy()) {
        return;
    }
    if (step == VOLUMES && volumes.count) {
        open_volumes();
    } else if (step == TARGETS) {
        show_targets(0);
    }
}

const char *copy_state(void)
{
    static char words[16];
    const struct job *job = &module_of("files")->now;
    const struct record *all = find_record(job, "total"), *done = find_record(job, "done");
    if (!job->running) {
        return NULL;
    }
    double total = all ? atof(all->field[1]) : 0;
    snprintf(words, sizeof(words), "%.0f%%", total > 0 && done ? 100 * atof(done->field[1]) / total : 0);
    return words;
}
