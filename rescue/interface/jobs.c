#define _GNU_SOURCE
#include "interface.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define JOBS 24
static struct job *jobs[JOBS];

static void run_child(char *const *command, int input, int output)
{
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    setpgid(0, 0);
    int nothing = open("/dev/null", O_RDWR);
    dup2(input >= 0 ? input : nothing, 0);
    dup2(output, 1);
    dup2(nothing, 2);
    execvp(command[0], command);
    _exit(127);
}

/* A pipe that already holds the input and then ends. */
static int pipe_with(const char *input)
{
    int ends[2];
    if (input == NULL || pipe2(ends, O_CLOEXEC)) {
        return -1;
    }
    ssize_t written = write(ends[1], input, strlen(input));
    close(ends[1]);
    return written < 0 ? -1 : ends[0];
}

void start_job(struct job *job, char *const *command)
{
    start_job_with(job, command, NULL);
}

void start_job_with(struct job *job, char *const *command, const char *input)
{
    int ends[2], place = 0;
    clear_job(job);
    while (place < JOBS && jobs[place] != NULL && jobs[place] != job) {
        place++;
    }
    if (place == JOBS || pipe2(ends, O_CLOEXEC)) {
        job->failed = true;
        return;
    }
    int given = pipe_with(input);
    job->started = seconds();
    job->process = fork();
    if (job->process == 0) {
        run_child(command, given, ends[1]);
    }
    if (given >= 0) {
        close(given);
    }
    close(ends[1]);
    if (job->process < 0) {
        close(ends[0]);
        job->failed = true;
        return;
    }
    fcntl(ends[0], F_SETFL, O_NONBLOCK);
    job->output = ends[0];
    job->running = true;
    jobs[place] = job;
}

void stop_job(struct job *job)
{
    if (job->running && job->process > 0) {
        kill(-job->process, SIGTERM);
    }
}

void clear_job(struct job *job)
{
    /* The jobs of rescue-job are not programs of this one. */
    if (job->running && job->process > 0) {
        stop_job(job);
        close(job->output);
    }
    for (int i = 0; i < job->count; i++) {
        free(job->records[i].text);
    }
    free(job->records);
    free(job->partial);
    *job = (struct job){0};
    for (int i = 0; i < JOBS; i++) {
        jobs[i] = jobs[i] == job ? NULL : jobs[i];
    }
}

bool is_kind(const struct record *record, const char *kind)
{
    return !strcmp(record->field[0], kind);
}

const struct record *find_record(const struct job *job, const char *kind)
{
    for (int i = job->count - 1; i >= 0; i--) {
        if (is_kind(&job->records[i], kind)) {
            return &job->records[i];
        }
    }
    return NULL;
}

/* Undoes \\, \n and \t in place, see copy.c. */
static void unescape(char *text)
{
    char *out = text;
    for (; *text; text++) {
        if (*text == '\\' && text[1]) {
            text++;
            *out++ = *text == 'n' ? '\n' : *text == 't' ? '\t' : *text;
        } else {
            *out++ = *text;
        }
    }
    *out = 0;
}

static struct record *place_for(struct job *job, const char *kind)
{
    /* Of a progress only the last one matters. */
    if (!strcmp(kind, "done") && find_record(job, kind)) {
        struct record *old = (struct record *)find_record(job, kind);
        free(old->text);
        return old;
    }
    if (job->count == job->room) {
        job->room = job->room ? job->room * 2 : 32;
        job->records = realloc(job->records, job->room * sizeof(*job->records));
    }
    return &job->records[job->count++];
}

void add_record(struct job *job, const char *line)
{
    char *text = strdup(line), *parts[FIELDS];
    int count = 0;
    for (char *from = text; from && count < FIELDS; count++) {
        parts[count] = from;
        from = strchr(from, '\t');
        if (from) {
            *from++ = 0;
        }
    }
    struct record *record = place_for(job, parts[0]);
    record->text = text;
    for (int i = 0; i < FIELDS; i++) {
        if (i < count) {
            unescape(parts[i]);
        }
        record->field[i] = i < count ? parts[i] : "";
    }
}

static void take(struct job *job, const char *data, size_t length)
{
    job->partial = realloc(job->partial, job->length + length + 1);
    memcpy(job->partial + job->length, data, length);
    job->length += length;
    job->partial[job->length] = 0;
    char *from = job->partial, *end;
    while ((end = memchr(from, '\n', job->partial + job->length - from)) != NULL) {
        *end = 0;
        if (job->take) {
            job->take(from);
        } else {
            add_record(job, from);
        }
        from = end + 1;
    }
    job->length -= from - job->partial;
    memmove(job->partial, from, job->length + 1);
}

static bool read_job(struct job *job)
{
    static char data[1 << 16];
    ssize_t length;
    bool changed = false;
    while ((length = read(job->output, data, sizeof(data))) > 0) {
        take(job, data, length);
        changed = true;
    }
    if (length == 0) {
        close(job->output);
        job->running = false;
        job->failed = job->count == 0;
        for (int i = 0; i < JOBS; i++) {
            jobs[i] = jobs[i] == job ? NULL : jobs[i];
        }
        changed = true;
    }
    return changed;
}

bool read_jobs(void)
{
    bool changed = false;
    for (int i = 0; i < JOBS; i++) {
        if (jobs[i]) {
            changed |= read_job(jobs[i]);
        }
    }
    return changed;
}

int job_outputs(int *outputs, int room)
{
    int count = 0;
    for (int i = 0; i < JOBS && count < room; i++) {
        if (jobs[i]) {
            outputs[count++] = jobs[i]->output;
        }
    }
    return count;
}

void reap_jobs(void)
{
    while (waitpid(-1, NULL, WNOHANG) > 0) {
    }
}
