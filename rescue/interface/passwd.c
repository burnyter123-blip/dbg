/* Reset a password: choose the account (opening an encrypted disk first if
 * needed), look at the plan, type the new password or clear it, ask, do it. */
#include "interface.h"
#include <stdio.h>
#include <string.h>
#include <strings.h>

static enum { FIND, UNLOCK, PLAN } step;
static struct job finding, planning, unlocking, starting;
/* The run whose end the person has seen. */
static int seen_run;
static char device[256], account[256], account_kind[16], locked[256];
static char password[128], again[128], key[128];

/* Makes a one-time pipe, starts the job with it, and sends the new password into
 * it. The password is in no argument; it comes on this helper's own input. */
static const char *const SEND_PASSWORD =
    "pipe=$(rescue-share key | cut -f2); [ -n \"$pipe\" ] || exit 1; "
    "rescue-job start password \"$1\" \"$2\" \"$pipe\" >/dev/null 2>&1; cat > \"$pipe\"";

static struct module *passwd(void)
{
    return module_of("password");
}

/* It runs, or its end was not seen yet. Either client may have started it. */
static bool shows_run(void)
{
    const struct module *module = passwd();
    return module->now.running || (module->run != seen_run && (module->last.count || module->last.failed));
}

static void find_accounts(void)
{
    char *command[] = {"rescue-passwd", "find", NULL};
    step = FIND;
    start_job(&finding, command);
}

void open_passwd(void)
{
    if (!shows_run() && step == FIND && !finding.running) {
        find_accounts();
    }
}

static void show_plan(int number)
{
    const struct record *record = &finding.records[number];
    snprintf(device, sizeof(device), "%s", record->field[1]);
    snprintf(account, sizeof(account), "%s", record->field[2]);
    snprintf(account_kind, sizeof(account_kind), "%s", record->field[4]);
    memset(password, 0, sizeof(password));
    memset(again, 0, sizeof(again));
    char *command[] = {"rescue-passwd", "plan", device, account, NULL};
    step = PLAN;
    to_top();
    start_job(&planning, command);
}

/* unlocking an encrypted disk */

static void show_unlock(int number)
{
    snprintf(locked, sizeof(locked), "%s", finding.records[number].field[1]);
    memset(key, 0, sizeof(key));
    clear_job(&unlocking);
    step = UNLOCK;
    to_top();
}

static void do_unlock(int unused)
{
    (void)unused;
    char *command[] = {"rescue-unlock", "open", locked, NULL};
    char line[sizeof(key) + 2];
    if (unlocking.running) {
        return;
    }
    snprintf(line, sizeof(line), "%s\n", key);
    start_job_with(&unlocking, command, line);
    explicit_bzero(line, sizeof(line));
    explicit_bzero(key, sizeof(key));
}

/* the reset */

static bool is_linux(void)
{
    return !strcmp(account_kind, "linux");
}

static void run(int unused)
{
    (void)unused;
    char *command[] = {"sh", "-c", (char *)SEND_PASSWORD, "sh", device, account, NULL};
    char line[sizeof(password) + 2];
    close_dialog();
    snprintf(line, sizeof(line), "%s\n", password);
    start_job_with(&starting, command, line);
    explicit_bzero(line, sizeof(line));
    explicit_bzero(password, sizeof(password));
    explicit_bzero(again, sizeof(again));
}

static void ask_to_run(int unused)
{
    (void)unused;
    const struct record *confirm = find_record(&planning, "confirm");
    static char question[300];
    if (is_linux()) {
        if (!*password) {
            return;
        }
        if (strcmp(password, again)) {
            return;
        }
    }
    snprintf(question, sizeof(question), "%s", confirm ? confirm->field[1] : "Reset the password?");
    ask(question, is_linux() ? "Claude does not see the new password. It writes to the disk of the PC."
                             : "Claude does not do this. It writes to the disk of the PC.",
        is_linux() ? "Reset" : "Clear", run, 0);
}

/* going back and starting over */

static void to_find(int unused)
{
    (void)unused;
    explicit_bzero(password, sizeof(password));
    explicit_bzero(again, sizeof(again));
    explicit_bzero(key, sizeof(key));
    to_top();
    find_accounts();
}

static void start_again(int unused)
{
    seen_run = passwd()->run;
    to_find(unused);
}

static void back_button(int unused)
{
    passwd_back();
}

/* drawing */

static void draw_find(int y)
{
    const struct module *module = passwd();
    y = draw_heading(module->title, module->about, y);
    int accounts = 0;
    for (int i = 0; i < finding.count; i++) {
        const struct record *record = &finding.records[i];
        if (is_kind(record, "system")) {
            y = draw_paragraph(record->field[1], look.text, y + UNIT(16), INK);
            if (*record->field[3]) {
                y = draw_paragraph(record->field[3], look.small, y + UNIT(1), FAINT);
            }
        } else if (is_kind(record, "account")) {
            y = draw_row(record->field[2], record->field[3], MUTE, y, show_plan, i);
            accounts++;
        }
    }
    if (finding.running || accounts == 0) {
        y = draw_paragraph(finding.running ? "Looking for accounts"
                                           : "No Windows or Linux was found on a readable disk.",
                           look.text, y + UNIT(12), FAINT);
    }
    for (int i = 0; i < finding.count; i++) {
        if (is_kind(&finding.records[i], "note")) {
            y = draw_row("Unlock an encrypted disk", finding.records[i].field[2], MUTE, y + UNIT(6), show_unlock, i);
        }
    }
    if (!finding.running) {
        draw_button(ZONE_PAGE, "Look again", false, view.left, y + UNIT(20), to_find, 0);
        y += UNIT(60);
    }
    view.end = y + UNIT(20);
}

static void draw_unlock(int y)
{
    const struct record *error = find_record(&unlocking, "error");
    y = draw_heading("Unlock the disk",
                     "Type its key: a BitLocker recovery key or password, a LUKS passphrase, or a FileVault "
                     "password. Nothing is cracked, and Claude does not see the key.",
                     y);
    y = draw_field("Key", key, sizeof(key), true, y);
    if (error || unlocking.running) {
        y = draw_wrapped(error ? error->field[1] : "Opening the disk", look.text, view.left + UNIT(110), y,
                         view.columns - UNIT(110), error ? BAD : FAINT);
    }
    draw_button(ZONE_PAGE, "Unlock", true, view.left + UNIT(110), y + UNIT(8), do_unlock, 0);
    view.end = y + UNIT(60);
}

static void draw_plan(int y)
{
    const struct record *refused = find_record(&planning, "error");
    if (planning.running) {
        draw_heading(account, "Looking at the account", y);
        return;
    }
    if (refused || planning.count == 0) {
        draw_heading("This account cannot be reset here",
                     refused ? refused->field[1] : "It could not be looked at. Nothing was changed.", y);
        return;
    }
    y = draw_heading(account, "This is what will be done:", y);
    y = draw_steps(&planning, "step", true, y);
    for (int i = 0; i < planning.count; i++) {
        if (is_kind(&planning.records[i], "note")) {
            y = draw_paragraph(planning.records[i].field[1], look.small, y + UNIT(10), FAINT);
        }
    }
    for (int i = 0; i < planning.count; i++) {
        if (is_kind(&planning.records[i], "warning")) {
            y = draw_paragraph(planning.records[i].field[1], look.text, y + UNIT(10), WARN);
        }
    }
    if (is_linux()) {
        y = draw_field("New password", password, sizeof(password), true, y + UNIT(14)) - UNIT(10);
        y = draw_field("Repeat", again, sizeof(again), true, y);
    }
    draw_button(ZONE_PAGE, is_linux() ? "Reset password" : "Clear password", true, view.left,
                y + UNIT(20), ask_to_run, 0);
    view.end = y + UNIT(80);
}

static void draw_run(int y)
{
    const struct job *job = job_of(passwd());
    const struct record *ready = find_record(job, "ready");
    const struct record *failed = find_record(job, "failed");
    failed = failed ? failed : find_record(job, "error");
    if (job->running) {
        y = draw_heading("Resetting", "Do not switch off the PC now.", y);
    } else if (ready) {
        y = draw_heading("Done", ready->field[1], y);
    } else {
        y = draw_heading("The reset did not work", failed ? failed->field[1] : "It ended without a reason.", y);
    }
    y = draw_steps(job, "step", false, y);
    if (!job->running) {
        draw_button(ZONE_PAGE, "Done", true, view.left, y + UNIT(20), start_again, 0);
        y += UNIT(60);
    }
    view.end = y + UNIT(20);
}

void draw_passwd(void)
{
    const struct module *module = passwd();
    int y = view.top + UNIT(28) - view.scroll;
    view.end = y;
    if (shows_run()) {
        draw_run(y);
        draw_header(module->words, NULL, NULL, false, NULL, 0);
        return;
    }
    switch (step) {
    case FIND: draw_find(y); break;
    case UNLOCK: draw_unlock(y); break;
    case PLAN: draw_plan(y); break;
    }
    draw_header(step == FIND ? "" : module->words, step == FIND ? NULL : back_button, NULL, false, NULL, 0);
}

bool passwd_back(void)
{
    if (step == FIND || shows_run()) {
        return false;
    }
    to_find(0);
    return true;
}

bool passwd_runs(void)
{
    return passwd()->now.running;
}

void passwd_ended(void)
{
    static bool shown;
    /* An opened disk brings its accounts; list them again. */
    if (step == UNLOCK && !unlocking.running && find_record(&unlocking, "open")) {
        clear_job(&unlocking);
        to_find(0);
    }
    if (shows_run() && !shown) {
        step = FIND;
        if (on_page(PAGE_PASSWORD)) {
            to_top();
        }
    }
    shown = shows_run();
}
