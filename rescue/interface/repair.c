/* Repair a Linux that does not start: find it, show the plan, ask, do it. */
#include "interface.h"
#include <stdio.h>
#include <string.h>

static enum { FIND, PLAN, RUN } step;
static struct job finding, planning, running;
static char device[256], name[256];

static void find_linux(void)
{
    char *command[] = {"rescue-repair", "find", NULL};
    step = FIND;
    start_job(&finding, command);
}

void open_repair(void)
{
    if (step == FIND && !finding.running) {
        find_linux();
    }
}

static void to_top(void)
{
    view.scroll = 0;
    zone = ZONE_PAGE;
    focus[ZONE_PAGE] = 0;
}

static void show_plan(int number)
{
    snprintf(device, sizeof(device), "%s", finding.records[number].field[1]);
    snprintf(name, sizeof(name), "%s", finding.records[number].field[2]);
    char *command[] = {"rescue-repair", "plan", device, NULL};
    step = PLAN;
    to_top();
    start_job(&planning, command);
}

static void run(int unused)
{
    char *command[] = {"rescue-repair", "run", device, NULL};
    close_dialog();
    step = RUN;
    to_top();
    start_job(&running, command);
}

static void ask_to_run(int unused)
{
    static char question[300];
    snprintf(question, sizeof(question), "Repair %s?", name);
    ask(question, "This writes to the disk of this PC. If the disk is failing, copy its files first.", "Repair", run, 0);
}

static void start_again(int unused)
{
    to_top();
    find_linux();
}

static void back_button(int unused)
{
    repair_back();
}

static void draw_find(int y)
{
    y = draw_heading("Repair a Linux that does not start",
        "Installs its boot loader again. This is the only tool here that writes to a disk of this PC, and it asks first.", y);
    int found = 0;
    for (int i = 0; i < finding.count; i++) {
        const struct record *system = &finding.records[i];
        if (is_kind(system, "system")) {
            y = draw_row(system->field[2], system->field[3], MUTE, y, show_plan, i);
            found++;
        }
    }
    if (finding.running || found == 0) {
        y = draw_paragraph(finding.running ? "Looking for Linux systems" : "No Linux was found on this PC.", look.text, y, FAINT);
    }
    for (int i = 0; i < finding.count; i++) {
        if (is_kind(&finding.records[i], "note")) {
            y = draw_paragraph(finding.records[i].field[1], look.small, y + UNIT(8), FAINT);
        }
    }
    view.end = y + UNIT(20);
}

static int draw_steps(const struct job *job, bool plan, int y)
{
    int last = -1, number = 0;
    for (int i = 0; i < job->count; i++) {
        last = is_kind(&job->records[i], "step") ? i : last;
    }
    for (int i = 0; i <= last; i++) {
        char words[16];
        const struct record *record = &job->records[i];
        if (!is_kind(record, "step")) {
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

static void draw_plan(int y)
{
    const struct record *refused = find_record(&planning, "refused"), *warning = find_record(&planning, "warning");
    if (planning.running) {
        draw_heading(name, "Looking at how it starts", y);
        return;
    }
    if (refused || planning.count == 0) {
        draw_heading("This Linux cannot be repaired here", refused ? refused->field[1] : "It could not be looked at. Nothing was changed.", y);
        return;
    }
    y = draw_heading(name, "This is what will be done:", y);
    y = draw_steps(&planning, true, y);
    if (warning) {
        y = draw_paragraph(warning->field[1], look.text, y + UNIT(8), WARN);
    }
    draw_button(ZONE_PAGE, "Repair", true, view.left, y + UNIT(20), ask_to_run, 0);
    view.end = y + UNIT(80);
}

static void draw_run(int y)
{
    const struct record *failed = find_record(&running, "failed");
    failed = failed ? failed : find_record(&running, "refused");
    if (running.running) {
        y = draw_heading("Repairing", "Do not switch off the PC now.", y);
    } else if (find_record(&running, "ready")) {
        y = draw_heading("Repaired", "Restart the PC and see whether it starts.", y);
    } else {
        y = draw_heading("The repair did not work", failed ? failed->field[1] : "It ended without a reason.", y);
    }
    y = draw_steps(&running, false, y);
    for (int i = 0; i < running.count; i++) {
        if (is_kind(&running.records[i], "line")) {
            y = draw_paragraph(running.records[i].field[1], look.mono, y + UNIT(3), MUTE);
        }
    }
    if (!running.running) {
        draw_button(ZONE_PAGE, "Done", true, view.left, y + UNIT(20), start_again, 0);
        y += UNIT(60);
    }
    view.end = y + UNIT(20);
}

void draw_repair(void)
{
    int y = view.top + UNIT(28) - view.scroll;
    view.end = y;
    switch (step) {
    case FIND: draw_find(y); break;
    case PLAN: draw_plan(y); break;
    case RUN: draw_run(y); break;
    }
    draw_header(step == FIND ? "" : "Repair Linux", step == PLAN ? back_button : NULL, NULL, false, NULL, 0);
}

bool repair_back(void)
{
    if (step != PLAN) {
        return false;
    }
    step = FIND;
    to_top();
    return true;
}

bool repair_runs(void)
{
    return running.running;
}
