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

static void run_child(char *const *command, int output)
{
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    setpgid(0, 0);
    int nothing = open("/dev/null", O_RDWR);
    dup2(nothing, 0);
    dup2(output, 1);
    dup2(nothing, 2);
    execvp(command[0], command);
    _exit(127);
}

void start_job(struct job *job, char *const *command)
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
    job->started = seconds();
    job->process = fork();
    if (job->process == 0) {
        run_child(command, ends[1]);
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
    if (job->running) {
        kill(-job->process, SIGTERM);
    }
}

void clear_job(struct job *job)
{
    if (job->running) {
        stop_job(job);
        close(job->output);
    }
    for (int i = 0; i < job->count; i++) {
        free((char *)job->records[i].field[0]);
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
        free((char *)old->field[0]);
        return old;
    }
    if (job->count == job->room) {
        job->room = job->room ? job->room * 2 : 32;
        job->records = realloc(job->records, job->room * sizeof(*job->records));
    }
    return &job->records[job->count++];
}

static void add_record(struct job *job, const char *line, size_t length, bool escaped)
{
    char *text = strndup(line, length), *parts[FIELDS];
    int count = 0;
    for (char *from = text; from && count < FIELDS; count++) {
        parts[count] = from;
        from = strchr(from, '\t');
        if (from) {
            *from++ = 0;
        }
    }
    struct record *record = place_for(job, parts[0]);
    for (int i = 0; i < FIELDS; i++) {
        if (i < count && escaped) {
            unescape(parts[i]);
        }
        record->field[i] = i < count ? parts[i] : "";
    }
}

/* Only rescue-copy writes names of files, and escapes them. */
static bool is_escaped(const char *line)
{
    static const char *kinds[] = {"file\t", "folder\t", "skipped\t", "done\t"};
    for (int i = 0; i < 4; i++) {
        if (!strncmp(line, kinds[i], strlen(kinds[i]))) {
            return true;
        }
    }
    return false;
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
        add_record(job, from, end - from, is_escaped(from));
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
