#include "interface.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* What the list does not have can be asked for, and has nothing to show. */
static struct module missing = {"", "", "", "", "", "", "", "", "", ""};
static struct job list, follower;
/* The answers of rescue-job. */
#define ASKED 16
static struct job asked[ASKED];
struct module *modules;
int module_count;

static void add_module(const struct record *record)
{
    const char *const *field = record->field;
    modules[module_count++] = (struct module){
        .name = field[1], .kind = field[2], .words = field[3], .title = field[4], .icon = field[5], .start = field[6],
        .button = field[7], .busy = field[8], .idle = field[9], .about = field[10],
    };
}

bool read_modules(void)
{
    char line[4096];
    FILE *output = popen("rescue modules", "re");
    while (output && fgets(line, sizeof(line), output)) {
        line[strcspn(line, "\n")] = 0;
        add_record(&list, line);
    }
    if (output) {
        pclose(output);
    }
    modules = calloc(list.count + 1, sizeof(*modules));
    for (int i = 0; i < list.count; i++) {
        if (is_kind(&list.records[i], "module")) {
            add_module(&list.records[i]);
        }
    }
    return module_count > 0;
}

struct module *module_named(const char *name)
{
    for (int i = 0; i < module_count; i++) {
        if (!strcmp(modules[i].name, name)) {
            return &modules[i];
        }
    }
    return &missing;
}

struct module *module_of(const char *kind)
{
    for (int i = 0; i < module_count; i++) {
        if (!strcmp(modules[i].kind, kind)) {
            return &modules[i];
        }
    }
    return &missing;
}

bool is_check(const struct module *module)
{
    return !strcmp(module->kind, "check") || !strcmp(module->kind, "page") || !strcmp(module->kind, "score");
}

bool starts_by(const struct module *module, const char *start)
{
    return !strcmp(module->start, start);
}

struct job *job_of(struct module *module)
{
    return module->now.running ? &module->now : &module->last;
}

static void ask_jobs(const char *word, const struct module *module, char *const *arguments)
{
    int count = 0, place = 0;
    while (arguments && arguments[count]) {
        count++;
    }
    while (place < ASKED - 1 && asked[place].running) {
        place++;
    }
    char **command = calloc(count + 4, sizeof(*command));
    command[0] = "rescue-job";
    command[1] = (char *)word;
    command[2] = (char *)module->name;
    for (int i = 0; i < count; i++) {
        command[3 + i] = arguments[i];
    }
    start_job(&asked[place], command);
    free(command);
}

void start_module(struct module *module, char *const *arguments)
{
    ask_jobs("start", module, arguments);
}

void restart_module(struct module *module)
{
    if (module == &missing) {
        return;
    }
    module->again = module->now.running;
    if (!module->now.running) {
        start_module(module, NULL);
    }
}

void stop_module(struct module *module)
{
    ask_jobs("stop", module, NULL);
}

const char *start_error(void)
{
    static char words[400];
    for (int i = 0; i < ASKED; i++) {
        const struct record *error = asked[i].running ? NULL : find_record(&asked[i], "error");
        if (error) {
            snprintf(words, sizeof(words), "%s", error->field[1]);
            clear_job(&asked[i]);
            return words;
        }
    }
    return NULL;
}

static void module_ended(struct module *module, const char *state)
{
    module->now.running = false;
    module->now.failed = !strcmp(state, "failed");
    /* A check that was stopped says nothing; the result before it stays. */
    if (is_check(module) && !strcmp(state, "stopped")) {
        clear_job(&module->now);
        module->dropped = true;
    } else {
        clear_job(&module->last);
        module->last = module->now;
        module->now = (struct job){0};
    }
    if (module->again) {
        module->again = false;
        start_module(module, NULL);
    }
}

/* job NAME STATE SECONDS RUN */
static void take_state(struct module *module, const struct record *record)
{
    int run = atoi(record->field[4]);
    if (run != module->run) {
        clear_job(&module->now);
        module->run = run;
        module->dropped = false;
        module->now.running = true;
        module->now.started = seconds() - atof(record->field[3]);
    }
    if (strcmp(record->field[2], "running") && module->now.running) {
        module_ended(module, record->field[2]);
    }
}

/* out NAME RUN KIND FIELD... */
static void take_output(struct module *module, const char *line)
{
    for (int i = 0; i < 3 && line; i++) {
        line = strchr(line, '\t');
        line += line != NULL;
    }
    if (line) {
        add_record(job_of(module), line);
    }
}

/* What never ran since the start of the PC runs once by itself. */
static void start_checks(void)
{
    static bool done;
    for (int i = 0; i < module_count && !done; i++) {
        if (starts_by(&modules[i], "auto") && modules[i].run == 0) {
            start_module(&modules[i], NULL);
        }
    }
    done = true;
}

static void take_line(const char *line)
{
    struct job parts = {0};
    add_record(&parts, line);
    const struct record *record = &parts.records[0];
    struct module *module = module_named(record->field[1]);
    if (is_kind(record, "alive")) {
        start_checks();
    } else if (module != &missing && is_kind(record, "job")) {
        take_state(module, record);
    } else if (module != &missing && is_kind(record, "out") && atoi(record->field[2]) == module->run && !module->dropped) {
        take_output(module, line);
    }
    clear_job(&parts);
}

void follow_jobs(void)
{
    char *command[] = {"rescue-job", "follow", NULL};
    static double started;
    if (follower.running || (started && seconds() - started < 1)) {
        return;
    }
    started = seconds();
    /* It tells everything again. */
    for (int i = 0; i < module_count; i++) {
        modules[i].run = 0;
    }
    start_job(&follower, command);
    follower.take = take_line;
}
