#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MODULES "/usr/local/share/rescue/modules"
#define JOBS "/run/rescue/jobs"
#define PACKS "/run/rescue/packs"
#define MOST 64
#define LOCK 9
#define ALIVE_SECONDS 10
#define DONE_SECONDS .5

struct state {
    char word[16];
    int run, process;
    double began, ended;
};

static struct module {
    char name[32], kind[16], words[64];
} modules[MOST];
static int module_count;

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static int refuse(const char *words)
{
    printf("error\t%s\n", words);
    return 1;
}

static void read_modules(void)
{
    char line[2048];
    FILE *file = fopen(MODULES, "re");
    while (file && module_count < MOST && fgets(line, sizeof(line), file)) {
        struct module *module = &modules[module_count];
        if (*line != '#' && sscanf(line, "%31[a-z]\t%15[a-z]\t%63[^\t]", module->name, module->kind, module->words) == 3) {
            module_count++;
        }
    }
    if (file) {
        fclose(file);
    }
}

static const struct module *find_module(const char *name)
{
    for (int i = 0; i < module_count; i++) {
        if (!strcmp(modules[i].name, name)) {
            return &modules[i];
        }
    }
    return NULL;
}

static bool is_check(const struct module *module)
{
    return !strcmp(module->kind, "check") || !strcmp(module->kind, "page") || !strcmp(module->kind, "score");
}

static const char *place(const char *name, const char *file)
{
    static char path[256];
    snprintf(path, sizeof(path), JOBS "/%s/%s", name, file);
    return path;
}

static const char *output_place(const char *name, int run)
{
    char file[32];
    snprintf(file, sizeof(file), "output-%d", run);
    return place(name, file);
}

static void make_place(const char *name)
{
    mkdir("/run/rescue", 0755);
    mkdir(JOBS, 0700);
    mkdir(place(name, ""), 0700);
}

static bool read_state(const char *name, struct state *state)
{
    FILE *file = fopen(place(name, "state"), "re");
    *state = (struct state){0};
    if (file == NULL) {
        return false;
    }
    int count = fscanf(file, "%15s %d %lf %lf %d", state->word, &state->run, &state->began, &state->ended, &state->process);
    fclose(file);
    return count == 5;
}

static void write_state(const char *name, const struct state *state)
{
    char fresh[256];
    snprintf(fresh, sizeof(fresh), "%s", place(name, "state.new"));
    FILE *file = fopen(fresh, "we");
    if (file) {
        fprintf(file, "%s %d %.3f %.3f %d\n", state->word, state->run, state->began, state->ended, state->process);
        fclose(file);
        rename(fresh, place(name, "state"));
    }
}

static bool is_locked(const char *name)
{
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    int file = open(place(name, "lock"), O_RDONLY | O_CLOEXEC);
    bool locked = file >= 0 && fcntl(file, F_OFD_GETLK, &lock) == 0 && lock.l_type != F_UNLCK;
    close(file);
    return locked;
}

static bool look_at(const char *name, struct state *state)
{
    if (!read_state(name, state)) {
        return false;
    }
    if (!strcmp(state->word, "running") && !is_locked(name)) {
        read_state(name, state);
        if (!strcmp(state->word, "running")) {
            strcpy(state->word, "failed");
            state->ended = seconds();
        }
    }
    return true;
}

static char **command_of(const struct module *module, char **arguments, int count)
{
    const struct {
        const char *kind, *program, *word;
    } tools[] = {{"files", "rescue-files", "copy"}, {"repair", "rescue-repair", "run"}, {"clone", "rescue-clone", "run"},
                 {"password", "rescue-passwd", "run"}, {"stress", "rescue-stress", "run"}, {"erase", "rescue-erase", "run"}};
    bool recover = !strcmp(module->kind, "recover");
    char **command = calloc(count + 4, sizeof(*command));
    bool check = is_check(module);
    command[0] = "rescue";
    command[1] = "fields";
    for (size_t i = 0; i < sizeof(tools) / sizeof(*tools); i++) {
        if (!strcmp(module->kind, tools[i].kind)) {
            command[0] = (char *)tools[i].program;
            command[1] = (char *)tools[i].word;
        }
    }
    if (recover) {
        command[0] = "rescue-recover";
        memcpy(command + 1, arguments, count * sizeof(*arguments));
        return command;
    }
    if (check) {
        command[2] = (char *)module->name;
    }
    memcpy(command + 2 + check, arguments, count * sizeof(*arguments));
    return command;
}

static bool is_recovery(char **arguments, int count)
{
    const char *words[] = {"deleted", "save", "content", "lost", "back", "undo"};
    for (size_t i = 0; count >= 2 && i < sizeof(words) / sizeof(*words); i++) {
        if (!strcmp(arguments[0], words[i])) {
            return !strncmp(arguments[1], "/dev/", 5);
        }
    }
    return false;
}

static const char *wrong_arguments(const struct module *module, char **arguments, int count)
{
    if (is_check(module)) {
        return count ? "A check takes no arguments." : NULL;
    }
    if (!strcmp(module->kind, "clone")) {
        return count < 3 ? "Say what to clone: SOURCE TARGET AGREED [OPTION...]. rescue-clone plan tells what AGREED is." : NULL;
    }
    if (!strcmp(module->kind, "password")) {
        return count < 3 || strncmp(arguments[0], "/dev/", 5) ? "Say whose password to reset: SYSTEM ACCOUNT PIPE." : NULL;
    }
    if (!strcmp(module->kind, "recover")) {
        return is_recovery(arguments, count) ? NULL : "Say what to recover: deleted|save|content|lost|back|undo DEVICE [...]. rescue-recover alone tells more.";
    }
    if (!strcmp(module->kind, "stress")) {
        return count != 1 || atoi(arguments[0]) < 1 ? "Say how long to test: MINUTES." : NULL;
    }
    if (!strcmp(module->kind, "erase")) {
        return count != 3 || strncmp(arguments[0], "/dev/", 5) ? "Say what to erase: DISK AGREED TYPED. rescue-erase plan tells what they are." : NULL;
    }
    bool files = !strcmp(module->kind, "files");
    if ((files ? count < 3 : count != 1) || strncmp(arguments[0], "/dev/", 5)) {
        return files ? "Say what to copy: DEVICE TARGET PATH..." : "Say which Linux to repair: DEVICE";
    }
    return NULL;
}

static const char *other_writer(const struct module *module)
{
    for (int i = 0; i < module_count && !is_check(module); i++) {
        if (&modules[i] != module && !is_check(&modules[i]) && is_locked(modules[i].name)) {
            return modules[i].words;
        }
    }
    return NULL;
}

static sigset_t hold_signals(void)
{
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGCHLD);
    sigaddset(&set, SIGTERM);
    sigprocmask(SIG_SETMASK, &set, NULL);
    return set;
}

static int run_tool(char **command, int output)
{
    int process = fork();
    if (process == 0) {
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        setpgid(0, 0);
        dup2(output, 1);
        close(LOCK);
        execvp(*command, command);
        _exit(127);
    }
    if (process > 0) {
        setpgid(process, process);
    }
    return process;
}

static int wait_for(int process, bool may_stop, bool *stopped)
{
    sigset_t set = hold_signals();
    int status = -1, signal;
    while (process > 0 && waitpid(process, &status, WNOHANG) == 0) {
        sigwait(&set, &signal);
        if (signal == SIGTERM && may_stop) {
            *stopped = true;
            kill(-process, SIGTERM);
        }
    }
    return status;
}

static bool writes_table(const struct module *module, char **arguments)
{
    return !strcmp(module->kind, "recover") && (!strcmp(arguments[0], "back") || !strcmp(arguments[0], "undo"));
}

static int run(const struct module *module, char **arguments, int count)
{
    struct state state;
    struct stat written;
    bool stopped = false;
    hold_signals();
    read_state(module->name, &state);
    int output = open(output_place(module->name, state.run), O_WRONLY | O_APPEND | O_CLOEXEC);
    int process = run_tool(command_of(module, arguments, count), output);
    bool may_stop = strcmp(module->kind, "repair") && strcmp(module->kind, "password") && !writes_table(module, arguments);
    int status = wait_for(process, may_stop, &stopped);
    bool good = status == 0 && fstat(output, &written) == 0 && written.st_size > 0;
    bool complete = good && (!strcmp(module->kind, "clone") || !strcmp(module->kind, "erase"));
    strcpy(state.word, stopped && !complete ? "stopped" : good ? "ended" : "failed");
    state.ended = seconds();
    write_state(module->name, &state);
    return 0;
}

static void begin_run(const char *name)
{
    struct state state;
    read_state(name, &state);
    int before = state.run;
    state = (struct state){.word = "running", .run = before + 1, .process = getpid(), .began = seconds()};
    close(open(output_place(name, state.run), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600));
    write_state(name, &state);
    unlink(output_place(name, before));
}

static void become_job(const char *name, char **arguments, int count, int told)
{
    char description[64], *start[] = {"systemd-run", "--scope", "--quiet", "--collect", "--expand-environment=no", description,
        "--", "/proc/self/exe", "run", (char *)name};
    char **command = calloc(10 + count + 1, sizeof(*command)), self[256] = "";
    snprintf(description, sizeof(description), "--description=rescue-job %s", name);
    memcpy(command, start, sizeof(start));
    memcpy(command + 10, arguments, count * sizeof(*arguments));
    if (readlink("/proc/self/exe", self, sizeof(self) - 1) > 0) {
        command[7] = self;
    }
    setsid();
    hold_signals();
    int nothing = open("/dev/null", O_RDWR | O_CLOEXEC);
    begin_run(name);
    for (int i = 0; i < 3; i++) {
        dup2(nothing, i);
    }
    close(told);
    execvp(*command, command);
    _exit(127);
}

static bool take_lock(const char *name)
{
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    int file = open(place(name, "lock"), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    return file >= 0 && fcntl(file, F_OFD_SETLK, &lock) == 0 && dup3(file, LOCK, 0) == LOCK;
}

static int start(const struct module *module, char **arguments, int count)
{
    const char *wrong = wrong_arguments(module, arguments, count);
    int ends[2];
    char nothing;
    if (wrong) {
        return refuse(wrong);
    }
    make_place(module->name);
    if (!take_lock(module->name)) {
        if (!is_locked(module->name)) {
            return refuse("The job cannot be started. The memory of the rescue system may be full; restart it.");
        }
        printf("running\t%s\n", module->name);
        return 0;
    }
    const char *other = other_writer(module);
    if (other) {
        printf("error\t%s is running. Wait for its end, or stop it.\n", other);
        return 1;
    }
    if (pipe2(ends, O_CLOEXEC)) {
        return refuse("The job cannot be started. Restart the rescue system.");
    }
    int process = fork();
    if (process == 0) {
        become_job(module->name, arguments, count, ends[1]);
    }
    close(ends[1]);
    if (process < 0) {
        return refuse("The job cannot be started. The memory of the rescue system may be full; restart it.");
    }
    while (read(ends[0], &nothing, 1) < 0 && errno == EINTR) {
    }
    printf("started\t%s\n", module->name);
    return 0;
}

static int stop(const struct module *module)
{
    struct state state;
    if (!strcmp(module->kind, "repair")) {
        return refuse("A repair cannot be stopped. Wait for its end.");
    }
    if (look_at(module->name, &state) && !strcmp(state.word, "running")) {
        kill(state.process, SIGTERM);
    }
    return 0;
}

static struct followed {
    const char *name;
    struct state state;
    int output;
    char *partial;
    size_t length;
    char *done;
    double done_at;
} followed[MOST];
static int followed_count;

static void send_line(const struct followed *job, const char *line)
{
    printf("out\t%s\t%d\t%s\n", job->name, job->state.run, line);
}

static void send_done(struct followed *job)
{
    if (job->done) {
        send_line(job, job->done);
        free(job->done);
        job->done = NULL;
        job->done_at = seconds();
    }
}

static void send_state(const struct followed *job)
{
    const struct state *state = &job->state;
    double end = strcmp(state->word, "running") ? state->ended : seconds();
    printf("job\t%s\t%s\t%d\t%d\n", job->name, state->word, (int)(end - state->began), state->run);
}

static void take_line(struct followed *job, const char *line)
{
    if (!strncmp(line, "done\t", 5) || !strncmp(line, "now\t", 4)) {
        free(job->done);
        job->done = strdup(line);
        return;
    }
    if (strncmp(line, "skipped\t", 8) && strncmp(line, "point\t", 6)) {
        send_done(job);
    }
    send_line(job, line);
}

static void read_output(struct followed *job)
{
    static char data[1 << 16];
    ssize_t length;
    while (job->output >= 0 && (length = read(job->output, data, sizeof(data))) > 0) {
        job->partial = realloc(job->partial, job->length + length + 1);
        memcpy(job->partial + job->length, data, length);
        job->length += length;
        char *from = job->partial, *end;
        while ((end = memchr(from, '\n', job->partial + job->length - from)) != NULL) {
            *end = 0;
            take_line(job, from);
            from = end + 1;
        }
        job->length -= from - job->partial;
        memmove(job->partial, from, job->length);
    }
}

static void begin_following(struct followed *job, const struct state *state)
{
    if (job->output >= 0) {
        close(job->output);
    }
    free(job->done);
    job->done = NULL;
    job->length = 0;
    job->state = *state;
    job->output = open(output_place(job->name, state->run), O_RDONLY | O_CLOEXEC);
    send_state(job);
}

static void update(struct followed *job)
{
    struct state state;
    if (!look_at(job->name, &state)) {
        return;
    }
    if (state.run != job->state.run) {
        begin_following(job, &state);
    }
    read_output(job);
    if (strcmp(state.word, job->state.word)) {
        send_done(job);
        job->state = state;
        send_state(job);
    }
    if (job->done && (strcmp(state.word, "running") || seconds() - job->done_at >= DONE_SECONDS)) {
        send_done(job);
    }
}

static void send_loading(void)
{
    static char told[256] = "loading\n";
    char now[256] = "loading\n", line[256], name[32], word[16], words[64];
    int percent, left, waited;
    FILE *file = fopen(PACKS "/state", "re");
    while (file && fgets(line, sizeof(line), file)) {
        if (sscanf(line, "%31[a-z]\t%15[a-z]\t%d\t%d\t%d\t%63[^\n]", name, word, &percent, &left, &waited, words) == 6 && waited &&
            strcmp(word, "ready") && strcmp(word, "wrong")) {
            snprintf(now, sizeof(now), "loading\t%s\t%s\t%d\t%d\t%s\n", name, word, percent, left, words);
            if (!strcmp(word, "loading")) {
                break;
            }
        }
    }
    if (file) {
        fclose(file);
    }
    if (strcmp(now, told)) {
        strcpy(told, now);
        fputs(now, stdout);
    }
}

static void add_followed(int watch, const char *name)
{
    make_place(name);
    followed[followed_count++] = (struct followed){.name = name, .output = -1};
    inotify_add_watch(watch, place(name, ""), IN_MODIFY | IN_MOVED_TO | IN_CLOSE_WRITE);
}

static bool wait_for_change(int watch, double alive_at)
{
    char events[4096];
    double until = alive_at;
    for (int i = 0; i < followed_count; i++) {
        if (followed[i].done && followed[i].done_at + DONE_SECONDS < until) {
            until = followed[i].done_at + DONE_SECONDS;
        }
    }
    double left = until - seconds();
    struct pollfd sources[] = {{.fd = watch, .events = POLLIN}, {.fd = 1}};
    poll(sources, 2, left > 0 ? left * 1000 + 1 : 0);
    while (read(watch, events, sizeof(events)) > 0) {
    }
    return sources[1].revents == 0;
}

static int follow(char **names, int count)
{
    int watch = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    double alive_at = 0;
    mkdir("/run/rescue", 0755);
    mkdir(PACKS, 0755);
    inotify_add_watch(watch, PACKS, IN_MOVED_TO);
    for (int i = 0; i < (count ? count : module_count); i++) {
        const struct module *module = count ? find_module(names[i]) : &modules[i];
        if (module == NULL || followed_count == MOST) {
            return refuse("There is no such module. rescue modules lists them.");
        }
        add_followed(watch, module->name);
    }
    do {
        for (int i = 0; i < followed_count; i++) {
            update(&followed[i]);
        }
        send_loading();
        if (seconds() >= alive_at) {
            printf("alive\n");
            alive_at = seconds() + ALIVE_SECONDS;
        }
    } while (fflush(stdout) == 0 && wait_for_change(watch, alive_at));
    return 0;
}

static int usage(void)
{
    fprintf(stderr, "rescue-job start NAME [ARGUMENT...]   starts a module as a job, or does nothing if it runs\n"
                    "rescue-job stop NAME                  asks it to end; a repair cannot be stopped\n"
                    "rescue-job follow [NAME...]           tells what the jobs do until it is ended\n"
                    "The names are those of rescue modules.\n");
    return 1;
}

int main(int count, char **arguments)
{
    if (count < 2) {
        return usage();
    }
    const char *word = arguments[1];
    read_modules();
    if (!strcmp(word, "follow")) {
        return follow(arguments + 2, count - 2);
    }
    const struct module *module = count > 2 ? find_module(arguments[2]) : NULL;
    if (count > 2 && module == NULL) {
        return refuse("There is no such module. rescue modules lists them.");
    }
    if (module && !strcmp(word, "start")) {
        return start(module, arguments + 3, count - 3);
    }
    if (module && !strcmp(word, "stop")) {
        return stop(module);
    }
    if (module && !strcmp(word, "run")) {
        return run(module, arguments + 3, count - 3);
    }
    return usage();
}
