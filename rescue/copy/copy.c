/*
 * Copies files for "rescue-files": rescue-copy TARGET SOURCE...
 *
 * TARGET is a new directory. What cannot be read is left out and told, and the
 * copy goes on; a file that was read only in part is not kept. Nothing that is
 * already there is changed. rescue-copy --list DIRECTORY shows what is in one.
 *
 * It writes lines with tabs, in which \ is \\, a line break \n and a tab \t:
 *   total BYTES FILES       what is to be copied
 *   done BYTES FILES PATH   ten times a second at most
 *   skipped PATH REASON
 *   writing                 the rest goes from memory to the target
 *   finished FILES SKIPPED, or stopped with the same, or error REASON
 *   folder NAME / file NAME BYTES   for --list
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <time.h>
#include <unistd.h>

#define MSDOS_MAGIC 0x4d44
#define PIECE (1 << 20)

static long long all_bytes, all_files, bytes, files, skipped;
static bool counting;
static double told;
static volatile sig_atomic_t stopped;

static void stop(int signal)
{
    stopped = 1;
}

static void put_escaped(const char *text)
{
    for (; *text; text++) {
        switch (*text) {
        case '\\': fputs("\\\\", stdout); break;
        case '\n': fputs("\\n", stdout); break;
        case '\t': fputs("\\t", stdout); break;
        default: putchar(*text);
        }
    }
}

static void skip(const char *path, const char *reason)
{
    if (counting) {
        return;
    }
    skipped++;
    printf("skipped\t");
    put_escaped(path);
    printf("\t%s\n", reason);
    fflush(stdout);
}

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static void tell(const char *path, bool now)
{
    if (!now && seconds() - told < .1) {
        return;
    }
    told = seconds();
    printf("done\t%lld\t%lld\t", bytes, files);
    put_escaped(path);
    putchar('\n');
    fflush(stdout);
}

/* The target has no room or is gone: going on would only skip all the rest. */
static bool target_failed(void)
{
    return errno == ENOSPC || errno == EIO || errno == EROFS || errno == ENODEV || errno == ENXIO || errno == EHOSTDOWN;
}

static void give_up(void)
{
    printf("error\t%s\n", errno == ENOSPC ? "The target is full. Choose a larger disk or fewer folders."
                                          : "The target cannot be written. Is it still plugged in?");
    exit(1);
}

/* How long the letter of UTF-8 is, or 0 if it is broken. */
static int letter_length(const unsigned char *text)
{
    int length = *text < 0x80 ? 1 : *text >= 0xf0 ? 4 : *text >= 0xe0 ? 3 : *text >= 0xc2 ? 2 : 0;
    for (int i = 1; i < length; i++) {
        if ((text[i] & 0xc0) != 0x80) {
            return 0;
        }
    }
    return length;
}

/* A name that FAT, exFAT, NTFS and network shares take as well. */
static void safe_name(const char *name, char *safe)
{
    char *out = safe;
    while (*name) {
        int length = letter_length((const unsigned char *)name);
        if (length == 0 || (unsigned char)*name < 32 || strchr("<>:\"\\|?*", *name)) {
            *out++ = '_';
            name++;
        } else {
            memcpy(out, name, length);
            out += length;
            name += length;
        }
    }
    if (out[-1] == '.' || out[-1] == ' ') {
        out[-1] = '_';
    }
    *out = 0;
}

/* Names that differ only in capitals are the same on many targets. */
static void number_name(const char *name, int number, char *numbered)
{
    const char *dot = strrchr(name, '.');
    int stem = dot && dot != name ? dot - name : (int)strlen(name);
    if (number == 1) {
        strcpy(numbered, name);
    } else {
        snprintf(numbered, NAME_MAX * 2, "%.*s (%d)%s", stem, name, number, name + stem);
    }
}

static int create_file(int target, const char *name, char *chosen)
{
    for (int number = 1; ; number++) {
        number_name(name, number, chosen);
        int file = openat(target, chosen, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
        if (file >= 0 || errno != EEXIST) {
            return file;
        }
    }
}

static int create_directory(int target, const char *name)
{
    char chosen[NAME_MAX * 2];
    for (int number = 1; ; number++) {
        number_name(name, number, chosen);
        if (mkdirat(target, chosen, 0755) == 0) {
            return openat(target, chosen, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        }
        if (errno != EEXIST) {
            return -1;
        }
    }
}

static void write_all(int file, const char *data, ssize_t length)
{
    while (length > 0) {
        ssize_t written = write(file, data, length);
        if (written < 0) {
            give_up();
        }
        data += written;
        length -= written;
    }
}

/* False if a place in the file cannot be read. */
static bool copy_data(int from, int to, const char *path)
{
    static char data[PIECE];
    ssize_t length = -1;
    while (!stopped && (length = read(from, data, sizeof(data))) > 0) {
        write_all(to, data, length);
        bytes += length;
        tell(path, false);
    }
    return !stopped && length == 0;
}

static void copy_file(int source, int target, const char *name, const char *path, const struct stat *status)
{
    char safe[NAME_MAX * 2], chosen[NAME_MAX * 2];
    struct statfs system;
    if (fstatfs(target, &system) == 0 && system.f_type == MSDOS_MAGIC && status->st_size >= 1LL << 32) {
        skip(path, "larger than 4 GB, which FAT32 cannot hold; format the disk as exFAT");
        return;
    }
    int from = openat(source, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (from < 0) {
        skip(path, "cannot be opened");
        return;
    }
    safe_name(name, safe);
    int to = create_file(target, safe, chosen);
    if (to < 0) {
        if (target_failed()) {
            give_up();
        }
        skip(path, "the target does not take this name");
        close(from);
        return;
    }
    long long before = bytes;
    if (copy_data(from, to, path)) {
        struct timespec times[2] = {status->st_atim, status->st_mtim};
        futimens(to, times);
        files++;
    } else {
        unlinkat(target, chosen, 0);
        bytes = before + status->st_size;
        if (!stopped) {
            skip(path, "the disk cannot read it");
        }
    }
    if (close(to)) {
        give_up();
    }
    close(from);
}

static void copy_entry(int source, int target, const char *name, const char *path);

static void copy_directory(int source, int target, const char *name, const char *path)
{
    char safe[NAME_MAX * 2], inner[PATH_MAX * 2];
    int from = openat(source, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC), to = -1;
    DIR *directory = from < 0 ? NULL : fdopendir(from);
    if (directory == NULL) {
        skip(path, "the folder cannot be opened");
        return;
    }
    if (!counting) {
        safe_name(name, safe);
        to = create_directory(target, safe);
        if (to < 0) {
            if (target_failed()) {
                give_up();
            }
            skip(path, "the target does not take this name");
            closedir(directory);
            return;
        }
    }
    struct dirent *entry;
    while (errno = 0, !stopped && (entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") && strcmp(entry->d_name, "..") &&
            snprintf(inner, sizeof(inner), "%s/%s", path, entry->d_name) < (int)sizeof(inner)) {
            copy_entry(from, to, entry->d_name, inner);
        }
    }
    if (errno) {
        skip(path, "the disk cannot read all of the folder");
    }
    closedir(directory);
    if (to >= 0) {
        close(to);
    }
}

static void copy_entry(int source, int target, const char *name, const char *path)
{
    struct stat status;
    if (fstatat(source, name, &status, AT_SYMLINK_NOFOLLOW)) {
        skip(path, "the disk cannot read it");
    } else if (S_ISDIR(status.st_mode)) {
        copy_directory(source, target, name, path);
    } else if (!S_ISREG(status.st_mode)) {
        skip(path, S_ISLNK(status.st_mode) ? "a link, not a file" : "not a file");
    } else if (counting) {
        all_bytes += status.st_size;
        all_files++;
    } else {
        copy_file(source, target, name, path, &status);
    }
}

static void copy_all(int target, char **sources)
{
    for (; *sources && !stopped; sources++) {
        char *path = strdup(*sources), *name = strrchr(path, '/');
        *name = 0;
        int parent = open(*path ? path : "/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (parent < 0) {
            skip(*sources, "the folder cannot be opened");
        } else {
            copy_entry(parent, target, name + 1, *sources);
            close(parent);
        }
        free(path);
    }
}

static int list(const char *path)
{
    DIR *directory = opendir(path);
    if (directory == NULL) {
        printf("error\tThis folder cannot be read.\n");
        return 1;
    }
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        struct stat status;
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) {
            continue;
        }
        bool known = fstatat(dirfd(directory), entry->d_name, &status, AT_SYMLINK_NOFOLLOW) == 0;
        if (!known || S_ISREG(status.st_mode)) {
            printf("file\t");
        } else if (S_ISDIR(status.st_mode)) {
            printf("folder\t");
        } else {
            continue;
        }
        put_escaped(entry->d_name);
        printf("\t%lld\n", known ? (long long)status.st_size : 0);
    }
    return 0;
}

int main(int count, char **arguments)
{
    if (count == 3 && !strcmp(arguments[1], "--list")) {
        return list(arguments[2]);
    }
    signal(SIGTERM, stop);
    /* Nobody reads the progress any more: the interface has ended. */
    signal(SIGPIPE, stop);
    struct statfs system;
    int target = count > 2 ? open(arguments[1], O_RDONLY | O_DIRECTORY | O_CLOEXEC) : -1;
    if (target < 0 || fstatfs(target, &system)) {
        fprintf(stderr, "rescue-copy TARGET SOURCE...\nrescue-copy --list DIRECTORY\n");
        return 1;
    }
    counting = true;
    copy_all(-1, arguments + 2);
    counting = false;
    printf("total\t%lld\t%lld\n", all_bytes, all_files);
    long long room = (long long)system.f_bavail * system.f_bsize;
    if (room < all_bytes) {
        printf("error\tThis needs %.1f GB, and the target has %.1f GB left. Choose a larger disk or fewer folders.\n",
               all_bytes / 1e9, room / 1e9);
        return 1;
    }
    copy_all(target, arguments + 2);
    /* What is only in memory is not saved yet. */
    printf("writing\n");
    fflush(stdout);
    if (syncfs(target)) {
        give_up();
    }
    tell("", true);
    printf(stopped ? "stopped\t%lld\t%lld\n" : "finished\t%lld\t%lld\n", files, skipped);
    return 0;
}
