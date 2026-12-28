#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PACKS "/usr/local/share/rescue/packs"
#define COMMANDS "/usr/local/share/rescue/pack-commands"
#define DRIVE "/dev/disk/by-label/RDBG"
#ifdef __i386__
#define SOURCE "/media/dongle/rescue32-%s.pack"
#else
#define SOURCE "/media/dongle/rescue-%s.pack"
#endif
#define COPY "/var/lib/rescue-packs/%s"
#define PLACE "/run/packs/%s"
#define STATE "/run/rescue/packs"
#define MOST 16
#define CHUNK (1 << 17)
#define NO_DRIVE_SECONDS 60
#define BAR 24

enum state { WAITING, LOADING, READY, WRONG };
static const char *const STATES[] = {"waiting", "loading", "ready", "wrong"};

static struct pack {
    char name[32], words[64], sha256[65];
    long long size, done;
    enum state state;
    int left;
} packs[MOST];
static int pack_count;

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static void pause_for(double time)
{
    nanosleep(&(struct timespec){.tv_sec = (time_t)time, .tv_nsec = (long)((time - (time_t)time) * 1e9)}, NULL);
}

static const char *path_of(const char *form, const char *name)
{
    static char paths[4][PATH_MAX];
    static int next;
    char *path = paths[next++ % 4];
    snprintf(path, PATH_MAX, form, name);
    return path;
}

static void read_packs(void)
{
    char line[512];
    FILE *file = fopen(PACKS, "re");
    while (file && pack_count < MOST && fgets(line, sizeof(line), file)) {
        struct pack *pack = &packs[pack_count];
        if (sscanf(line, "%31[a-z]\t%lld\t%64[0-9a-f]\t%63[^\n]", pack->name, &pack->size, pack->sha256, pack->words) == 4) {
            pack_count++;
        }
    }
    if (file) {
        fclose(file);
    }
}

static struct pack *find_pack(const char *name)
{
    for (int i = 0; i < pack_count; i++) {
        if (!strcmp(packs[i].name, name)) {
            return &packs[i];
        }
    }
    return NULL;
}

static bool is_mounted(const struct pack *pack)
{
    struct stat place, around;
    return stat(path_of(PLACE, pack->name), &place) == 0 && stat("/run/packs", &around) == 0 && place.st_dev != around.st_dev;
}

static bool is_waited_for(const struct pack *pack)
{
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    int file = open(path_of(STATE "/%s.wanted", pack->name), O_RDWR | O_CLOEXEC);
    bool waited = file >= 0 && fcntl(file, F_OFD_GETLK, &lock) == 0 && lock.l_type != F_UNLCK;
    close(file);
    return waited;
}

static void write_states(void)
{
    FILE *file = fopen(STATE "/state.new", "we");
    if (file == NULL) {
        return;
    }
    for (int i = 0; i < pack_count; i++) {
        const struct pack *pack = &packs[i];
        fprintf(file, "%s\t%s\t%d\t%d\t%d\t%s\n", pack->name, STATES[pack->state], (int)(pack->done * 100 / pack->size), pack->left,
                is_waited_for(pack), pack->words);
    }
    fclose(file);
    rename(STATE "/state.new", STATE "/state");
}

static bool read_state(struct pack *pack, int *percent)
{
    char line[256], name[32], word[16];
    int left;
    FILE *file = fopen(STATE "/state", "re");
    bool found = false;
    while (file && !found && fgets(line, sizeof(line), file)) {
        found = sscanf(line, "%31[a-z]\t%15[a-z]\t%d\t%d", name, word, percent, &left) == 4 && !strcmp(name, pack->name);
    }
    if (file) {
        fclose(file);
    }
    if (found) {
        pack->left = left;
        for (enum state state = WAITING; state <= WRONG; state++) {
            if (!strcmp(word, STATES[state])) {
                pack->state = state;
            }
        }
    }
    return found;
}

static int run(char *const command[], char *answer, size_t size)
{
    int ends[2], status = -1;
    if (pipe2(ends, O_CLOEXEC)) {
        return -1;
    }
    int process = fork();
    if (process == 0) {
        dup2(ends[1], 1);
        execvp(*command, command);
        _exit(127);
    }
    close(ends[1]);
    size_t length = 0;
    ssize_t count;
    char rest[256];
    while ((count = length < size ? read(ends[0], answer + length, size - length) : read(ends[0], rest, sizeof(rest))) > 0) {
        length += length < size ? count : 0;
    }
    close(ends[0]);
    return process > 0 && waitpid(process, &status, 0) == process ? status : -1;
}

static bool is_right(const struct pack *pack)
{
    char sum[64] = "";
    char *command[] = {"sha256sum", (char *)path_of(COPY, pack->name), NULL};
    return run(command, sum, sizeof(sum)) == 0 && !memcmp(sum, pack->sha256, sizeof(sum));
}

static bool mount_pack(const struct pack *pack)
{
    const char *place = path_of(PLACE, pack->name);
    char *command[] = {"mount", "-t", "squashfs", "-o", "ro,loop", (char *)path_of(COPY, pack->name), (char *)place, NULL};
    mkdir(place, 0755);
    return run(command, NULL, 0) == 0;
}

static void look_for_devices(void)
{
    char *command[] = {"udevadm", "trigger", "--action=add", "--subsystem-match=pci", "--subsystem-match=usb",
                       "--subsystem-match=platform", "--subsystem-match=acpi", "--subsystem-match=wmi", "--subsystem-match=virtio",
                       "--subsystem-match=hid", "--subsystem-match=i2c", NULL};
    run(command, NULL, 0);
}

static bool finish(struct pack *pack)
{
    pack->left = 0;
    pack->state = is_right(pack) && mount_pack(pack) ? READY : WRONG;
    if (pack->state == WRONG) {
        unlink(path_of(COPY, pack->name));
        pack->done = 0;
    } else if (!strcmp(pack->name, "drivers")) {
        look_for_devices();
    }
    return pack->state == READY;
}

static struct pack *next_pack(void)
{
    struct pack *next = NULL;
    struct timespec first = {0};
    for (int i = 0; i < pack_count; i++) {
        struct stat wanted;
        if (packs[i].state == READY || packs[i].state == WRONG) {
            continue;
        }
        if (stat(path_of(STATE "/%s.wanted", packs[i].name), &wanted) == 0) {
            bool is_earlier = wanted.st_mtim.tv_sec < first.tv_sec ||
                              (wanted.st_mtim.tv_sec == first.tv_sec && wanted.st_mtim.tv_nsec < first.tv_nsec);
            if (first.tv_sec == 0 || is_earlier) {
                next = &packs[i];
                first = wanted.st_mtim;
            }
        } else if (next == NULL) {
            next = &packs[i];
        }
    }
    return next;
}

static int open_source(struct pack *pack)
{
    struct stat found;
    if (access(DRIVE, F_OK)) {
        return -1;
    }
    int source = open(path_of(SOURCE, pack->name), O_RDONLY | O_CLOEXEC);
    if (source < 0 && errno != ENOENT) {
        return -1;
    }
    if (source < 0 || fstat(source, &found) || found.st_size != pack->size) {
        pack->state = WRONG;
        close(source);
        return -1;
    }
    return source;
}

static bool copy_chunk(struct pack *pack, int source)
{
    static char data[CHUNK];
    int copy = open(path_of(COPY, pack->name), O_WRONLY | O_CREAT | O_CLOEXEC, 0600);
    ssize_t length = pread(source, data, sizeof(data), pack->done);
    bool good = copy >= 0 && length > 0 && pwrite(copy, data, length, pack->done) == length;
    close(copy);
    if (good) {
        posix_fadvise(source, 0, pack->done + length, POSIX_FADV_DONTNEED);
        pack->done += length;
    }
    return good;
}

static void look_again(double *looked_at)
{
    if (seconds() - *looked_at < 5) {
        return;
    }
    *looked_at = seconds();
    for (int i = 0; i < pack_count; i++) {
        struct stat found;
        if (packs[i].state == WRONG && packs[i].done == 0 && is_waited_for(&packs[i]) && access(DRIVE, F_OK) == 0 &&
            stat(path_of(SOURCE, packs[i].name), &found) == 0 && found.st_size == packs[i].size) {
            packs[i].state = WAITING;
        }
    }
}

static int serve(void)
{
    struct pack *open_pack = NULL;
    int source = -1;
    double told = 0, looked_at = 0, speed = 0;
    mkdir("/run/rescue", 0755);
    mkdir(STATE, 0755);
    mkdir("/run/packs", 0755);
    mkdir("/var/lib/rescue-packs", 0700);
    for (int i = 0; i < pack_count; i++) {
        struct stat copy;
        if (is_mounted(&packs[i])) {
            packs[i].state = READY;
            packs[i].done = packs[i].size;
        } else if (stat(path_of(COPY, packs[i].name), &copy) == 0) {
            packs[i].done = copy.st_size;
        }
    }
    write_states();
    while (true) {
        struct pack *pack = next_pack();
        if (pack == NULL || pack != open_pack) {
            close(source);
            source = -1;
            open_pack = NULL;
        }
        if (pack == NULL) {
            look_again(&looked_at);
            pause_for(1);
            if (next_pack() != NULL) {
                write_states();
            }
            bool all = true;
            for (int i = 0; i < pack_count; i++) {
                all &= packs[i].state == READY;
            }
            if (all) {
                write_states();
                return 0;
            }
            continue;
        }
        if (pack->done < pack->size && source < 0 && (source = open_source(pack)) < 0) {
            if (pack->state == LOADING) {
                pack->state = WAITING;
            }
            write_states();
            pause_for(access(DRIVE, F_OK) ? .3 : pack->state == WRONG ? 0 : 3);
            continue;
        }
        open_pack = pack;
        double began = seconds();
        pack->state = LOADING;
        if (pack->done < pack->size && !copy_chunk(pack, source)) {
            close(source);
            source = -1;
            pack->state = WAITING;
            write_states();
            pause_for(.5);
            continue;
        }
        double now = CHUNK / (seconds() - began);
        speed = speed == 0 ? now : speed * .95 + now * .05;
        pack->left = (int)((pack->size - pack->done) / speed) + 1;
        if (pack->done >= pack->size) {
            finish(pack);
            write_states();
        } else if (seconds() - told > .25) {
            told = seconds();
            write_states();
        }
    }
}

static int want(struct pack *pack, bool waits)
{
    const char *path = path_of(STATE "/%s.wanted", pack->name);
    int file = open(path, O_RDWR | O_CLOEXEC);
    if (file < 0) {
        mkdir("/run/rescue", 0755);
        mkdir(STATE, 0755);
        file = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    }
    if (waits) {
        struct flock lock = {.l_type = F_RDLCK, .l_whence = SEEK_SET};
        fcntl(file, F_OFD_SETLK, &lock);
    }
    return file;
}

static int open_screen(void)
{
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    char lock_name[64];
    struct stat screen;
    int file = open("/dev/tty", O_WRONLY | O_CLOEXEC);
    if (file < 0 || fstat(file, &screen)) {
        return -1;
    }
    snprintf(lock_name, sizeof(lock_name), STATE "/screen-%d", (int)getsid(0));
    int drawing = open(lock_name, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (drawing < 0 || fcntl(drawing, F_OFD_SETLK, &lock)) {
        close(drawing);
        close(file);
        return -1;
    }
    return file;
}

static bool is_plain(void)
{
    const char *kind = getenv("TERM");
    return kind == NULL || !strcmp(kind, "dumb");
}

static void draw(int screen, const struct pack *pack, int percent)
{
    char bar[BAR * 3 + 1] = "", left[48] = "";
    if (screen < 0) {
        return;
    }
    if (is_plain()) {
        static bool told;
        if (!told) {
            dprintf(screen, "Loading %s from the dongle ...\n", pack->words);
        }
        told = true;
        return;
    }
    if (pack->state == WAITING && access(DRIVE, F_OK)) {
        dprintf(screen, "\r\033[K  Plug in the dongle to load %s.", pack->words);
        return;
    }
    for (int i = 0; i < BAR; i++) {
        strcat(bar, i < percent * BAR / 100 ? "█" : "░");
    }
    if (pack->state == LOADING && pack->left > 0) {
        snprintf(left, sizeof(left), "  about %d s", pack->left);
    }
    dprintf(screen, "\r\033[K  Loading %s  %s %3d%%%s", pack->words, bar, percent, left);
}

static const char *wait_for(struct pack *pack)
{
    static char problem[256];
    double drive_seen = seconds(), began = seconds();
    int percent = 0, screen = -1;
    if (is_mounted(pack)) {
        return NULL;
    }
    int file = want(pack, true);
    screen = open_screen();
    problem[0] = 0;
    while (!is_mounted(pack)) {
        bool known = read_state(pack, &percent);
        if (access(DRIVE, F_OK) == 0 || pack->state == LOADING) {
            drive_seen = seconds();
        }
        if (known && pack->state == WRONG && seconds() - began > 8) {
            snprintf(problem, sizeof(problem), "%s are missing on the SD card, or do not fit this rescue system. "
                     "Update the SD card, then start the rescue system again.", pack->words);
            break;
        }
        if (seconds() - drive_seen > NO_DRIVE_SECONDS) {
            snprintf(problem, sizeof(problem), "%s could not be loaded, because the dongle is not plugged in.", pack->words);
            break;
        }
        draw(screen, pack, percent);
        pause_for(.1);
    }
    if (screen >= 0 && !is_plain()) {
        dprintf(screen, "\r\033[K");
    }
    close(screen);
    close(file);
    problem[0] = problem[0] >= 'a' ? problem[0] - 'a' + 'A' : problem[0];
    return problem[0] ? problem : NULL;
}

static bool find_command(const char *called, char *name, char *path)
{
    char line[PATH_MAX + 256], entry[256];
    const char *slash = strrchr(called, '/');
    const char *command = slash ? slash + 1 : called;
    bool found = false;
    FILE *file = fopen(COMMANDS, "re");
    while (file && !found && fgets(line, sizeof(line), file)) {
        found = sscanf(line, "%255[^\t]\t%31[a-z]\t%4095[^\n]", entry, name, path) == 3 && !strcmp(entry, command);
    }
    if (file) {
        fclose(file);
    }
    return found;
}

static int become(char **arguments)
{
    char name[32], path[PATH_MAX], real[PATH_MAX + 64];
    const char *called = (const char *)getauxval(AT_EXECFN);
    if (!find_command(arguments[0], name, path) && (called == NULL || !find_command(called, name, path))) {
        fprintf(stderr, "%s: no pack has this command\n", arguments[0]);
        return 127;
    }
    struct pack *pack = find_pack(name);
    const char *problem = pack ? wait_for(pack) : "This rescue system is not complete.";
    if (problem) {
        fprintf(stderr, "%s: %s\n", arguments[0], problem);
        return 127;
    }
    snprintf(real, sizeof(real), PLACE "%s", name, path);
    execv(real, arguments);
    fprintf(stderr, "%s: %s\n", arguments[0], strerror(errno));
    return 126;
}

static int usage(void)
{
    fprintf(stderr, "rescue-pack list           the packs of tools and how far they are loaded\n"
                    "rescue-pack want NAME...   loads these next, and does not wait\n"
                    "rescue-pack load NAME...   loads these next, and waits\n");
    return 1;
}

int main(int count, char **arguments)
{
    char *slash = strrchr(arguments[0], '/');
    read_packs();
    if (strcmp(slash ? slash + 1 : arguments[0], "rescue-pack")) {
        return become(arguments);
    }
    const char *word = count > 1 ? arguments[1] : "";
    if (!strcmp(word, "serve")) {
        return serve();
    }
    if (!strcmp(word, "list")) {
        char *command[] = {"cat", STATE "/state", NULL};
        execvp(*command, command);
        return 1;
    }
    bool waits = !strcmp(word, "load");
    if (count < 3 || (!waits && strcmp(word, "want"))) {
        return usage();
    }
    for (int i = 2; i < count; i++) {
        struct pack *pack = find_pack(arguments[i]);
        if (pack == NULL) {
            fprintf(stderr, "There is no pack %s.\n", arguments[i]);
            return 1;
        }
        close(want(pack, false));
    }
    for (int i = 2; waits && i < count; i++) {
        const char *problem = wait_for(find_pack(arguments[i]));
        if (problem) {
            fprintf(stderr, "%s\n", problem);
            return 1;
        }
    }
    return 0;
}
