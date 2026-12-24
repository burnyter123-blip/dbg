/* Rescue files: choose a volume, tick folders, choose a target, copy. */
#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

static enum { VOLUMES, BROWSE, TARGETS, SHARE } step;
static struct job volumes, opening, listing, targets;
static const struct record **entries;
static int entry_count, chosen_volume;
static char source[256], top[512], path[4096], target_name[256];
static char **ticked;
static int ticked_count;
static char share[256], user[128], password[128];
static bool asks_to_stop;
/* The copy whose end the person has seen. */
static int seen_run;
/* The folder that was left, to choose its line again. */
static char left_folder[256];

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

static void list_folder(void)
{
    char *command[] = {"rescue-copy", "--list", path, NULL};
    entry_count = 0;
    start_job(&listing, command);
    view.scroll = 0;
    focus[ZONE_PAGE] = 0;
}

static void open_volume(int number)
{
    snprintf(source, sizeof(source), "%s", volumes.records[number].field[1]);
    char *command[] = {"rescue-files", "open", source, NULL};
    chosen_volume = number;
    start_job(&opening, command);
}

static int compare(const void *one, const void *other)
{
    const struct record *a = *(const struct record **)one, *b = *(const struct record **)other;
    int kinds = is_kind(b, "folder") - is_kind(a, "folder");
    return kinds ? kinds : strcasecmp(a->field[1], b->field[1]);
}

static void sort_entries(void)
{
    entries = realloc(entries, (listing.count + 1) * sizeof(*entries));
    entry_count = 0;
    for (int i = 0; i < listing.count; i++) {
        if (is_kind(&listing.records[i], "folder") || is_kind(&listing.records[i], "file")) {
            entries[entry_count++] = &listing.records[i];
        }
    }
    qsort(entries, entry_count, sizeof(*entries), compare);
    for (int i = 0; i < entry_count && *left_folder; i++) {
        if (!strcmp(entries[i]->field[1], left_folder)) {
            focus[ZONE_PAGE] = i;
        }
    }
    *left_folder = 0;
}

static void to_top(void)
{
    view.scroll = 0;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
}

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
        snprintf(top, sizeof(top), "%s", place->field[1]);
        snprintf(path, sizeof(path), "%s", top);
        clear_job(&opening);
        forget_ticks();
        step = BROWSE;
        list_folder();
    }
    if (!listing.running && listing.count && entry_count == 0) {
        sort_entries();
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
    char full[sizeof(path) + 256];
    snprintf(full, sizeof(full), "%s/%s", path, entries[number]->field[1]);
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
    if (!is_kind(entries[number], "folder") || on_box) {
        toggle(number);
        return;
    }
    size_t length = strlen(path);
    snprintf(path + length, sizeof(path) - length, "/%s", entries[number]->field[1]);
    list_folder();
}

static void show_targets(int unused)
{
    char *command[] = {"rescue-files", "targets", source, NULL};
    step = TARGETS;
    to_top();
    start_job(&targets, command);
}

static void copy_now(int unused)
{
    char **arguments = calloc(ticked_count + 3, sizeof(*arguments));
    arguments[0] = source;
    arguments[1] = step == SHARE ? share : target_name;
    for (int i = 0; i < ticked_count; i++) {
        arguments[2 + i] = ticked[i];
    }
    close_dialog();
    setenv("RESCUE_USER", *user ? user : "guest", 1);
    setenv("RESCUE_PASSWORD", password, 1);
    start_module(module_of("files"), arguments);
    unsetenv("RESCUE_USER");
    unsetenv("RESCUE_PASSWORD");
    free(arguments);
}

static void choose_target(int number)
{
    static char question[320];
    const struct record *target = &targets.records[number];
    snprintf(target_name, sizeof(target_name), "%s", target->field[1]);
    snprintf(question, sizeof(question), "Copy to %s?", target->field[2]);
    ask(question, "Everything goes into a new folder there, \u201cRescued files\u201d. What is already on it stays as it is.", "Copy", copy_now, 0);
}

static void open_share(int unused)
{
    step = SHARE;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
}

static void check_share(int unused)
{
    if (strchr(share, '/') == NULL || strlen(share) < 4) {
        ask("The address is missing", "Write it as //server/share, for example //192.168.1.10/backup.", NULL, NULL, 0);
    } else {
        copy_now(0);
    }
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

static const char *size_words(double bytes, char *words, size_t size)
{
    const char *units[] = {"bytes", "KB", "MB", "GB", "TB"};
    int unit = 0;
    while (bytes >= 999.5 && unit < 4) {
        bytes /= 1000;
        unit++;
    }
    snprintf(words, size, unit > 0 && bytes < 10 ? "%.1f %s" : "%.0f %s", bytes, units[unit]);
    return words;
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

static void draw_box(int x, int y, bool on, bool inherited)
{
    int size = UNIT(17);
    if (on) {
        fill_round(x, y, size, size, UNIT(5), inherited ? FAINT : INK);
        draw_scaled(look.tick, x + UNIT(2), y + UNIT(2), size - 2 * UNIT(2), PAGE);
    } else {
        draw_ring(x, y, size, size, UNIT(5), 1.5 * scale, FAINT);
    }
}

static int draw_entry(int number, int y)
{
    const struct record *entry = entries[number];
    int rows = UNIT(34), inset = UNIT(12), x = view.left - inset, columns = view.columns + 2 * inset;
    bool chosen = add_item(ZONE_PAGE, x, y, columns, rows, choose_entry, number);
    if (y + rows < view.top || y > view.bottom) {
        return y + rows;
    }
    if (chosen) {
        fill_round(x, y, columns, rows, UNIT(8), CHOSEN);
    }
    char full[sizeof(path) + 256], words[32];
    snprintf(full, sizeof(full), "%s/%s", path, entry->field[1]);
    int tick = find_tick(full), text_at = y + (rows - look.text->height) / 2, right = view.left + view.columns;
    bool folder = is_kind(entry, "folder");
    draw_box(view.left, y + (rows - UNIT(17)) / 2, tick >= 0, tick >= 0 && strcmp(ticked[tick], full));
    draw_picture(folder ? look.folder : look.file, view.left + UNIT(30), y + (rows - look.file->height) / 2, FAINT);
    draw_text_within(entry->field[1], look.text, view.left + UNIT(58), text_at, view.columns - UNIT(160), INK);
    if (folder) {
        draw_picture(look.right, right - look.right->width + UNIT(4), y + (rows - look.right->height) / 2, FAINT);
    } else {
        size_words(atof(entry->field[2]), words, sizeof(words));
        draw_text(words, look.small, right - text_width(words, look.small), y + (rows - look.small->height) / 2, FAINT);
    }
    return y + rows;
}

static void draw_browse(int y)
{
    const struct record *error = find_record(&listing, "error");
    y = draw_paragraph("Enter opens a folder, Space ticks it, Tab goes to the button at the top.", look.small, y, FAINT) + UNIT(10);
    if (listing.running || error || entry_count == 0) {
        draw_paragraph(listing.running ? "Reading the folder" : error ? "This folder cannot be read. Go back and try another one."
            : "This folder is empty.", look.text, y, error ? BAD : FAINT);
        return;
    }
    for (int i = 0; i < entry_count; i++) {
        y = draw_entry(i, y);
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
    y = draw_row("Network share", "a folder of another PC or a NAS", MUTE, y, open_share, 0);
    view.end = y + UNIT(20);
}

static int draw_field(const char *name, char *text, size_t size, bool hidden, int y)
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

static void draw_share(int y)
{
    y = draw_heading("Network share", "Write its address as //server/share. The name and the password are those of the share; many need none.", y);
    y = draw_field("Address", share, sizeof(share), false, y);
    y = draw_field("Name", user, sizeof(user), false, y);
    y = draw_field("Password", password, sizeof(password), true, y);
    draw_button(ZONE_PAGE, "Copy", true, view.left + UNIT(110), y + UNIT(8), check_share, 0);
    view.end = y + UNIT(60);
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
        snprintf(line, sizeof(line), "%s of %s%s", size_words(bytes, now, sizeof(now)), size_words(total, end, sizeof(end)),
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
    const struct record *error = find_record(job, "error"), *folder = find_record(job, "folder");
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
                 folder ? folder->field[1] : "", folder && strncmp(folder->field[2], "/dev/", 5) ? " on the share" : ". You can unplug the disk now");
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
    case SHARE: draw_share(y); break;
    }
    snprintf(title, sizeof(title), "%.60s%.180s", volumes.count > chosen_volume ? volumes.records[chosen_volume].field[2] : "",
             strlen(path + strlen(top)) > 170 ? path + strlen(path) - 170 : path + strlen(top));
    draw_header(step == BROWSE ? title : step == VOLUMES ? "" : module_of("files")->words, step == VOLUMES ? NULL : back_button,
                step == BROWSE && ticked_count ? button : NULL, true, show_targets, 0);
}

static void go_up(void)
{
    char *slash = strrchr(path, '/');
    snprintf(left_folder, sizeof(left_folder), "%s", slash + 1);
    *slash = 0;
    list_folder();
}

/* One step back; false if there is none. */
bool files_back(void)
{
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
    view.scroll = 0;
    if (shows_copy()) {
        return false;
    } else if (step == BROWSE && strcmp(path, top)) {
        go_up();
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
    if (shows_copy() || step != BROWSE || key != SPACE || zone != ZONE_PAGE || focus[ZONE_PAGE] >= entry_count) {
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
