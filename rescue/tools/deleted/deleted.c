#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <tsk/libtsk.h>
#include <unistd.h>

#define KINDS "/usr/local/share/rescue/file-kinds"
#define NO_FOLDER "Without a folder"
#define MOST_FILES 400000
#define PIECE (1 << 20)
#define SAMPLE (1 << 16)
#define TELL_SECONDS .5

struct file {
    char *path;
    TSK_INUM_T number;
    long long bytes, changed;
    bool partly;
};

static struct file *files;
static size_t file_count, file_room, gone_count;

static struct bin_name {
    char *there, *before;
} *bin_names;
static size_t bin_count;

static bool looks_for_zeros, is_full;
static volatile sig_atomic_t stopped;

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static void write_word(FILE *to, const char *word)
{
    for (; *word; word++) {
        switch (*word) {
        case '\\': fputs("\\\\", to); break;
        case '\n': fputs("\\n", to); break;
        case '\t': fputs("\\t", to); break;
        default: putc(*word, to);
        }
    }
}

static int refuse(const char *words)
{
    printf("error\t%s\n", words);
    return 1;
}

static void *need(void *memory)
{
    if (memory == NULL) {
        exit(refuse("The memory of the rescue system is full. Restart it and try again."));
    }
    return memory;
}

static const char *ending_of(const char *path)
{
    const char *name = strrchr(path, '/');
    const char *dot = strrchr(name ? name : path, '.');
    return dot ? dot + 1 : "";
}

static char *endings_of_kind(const char *kind)
{
    char line[4096];
    FILE *list = fopen(KINDS, "re");
    while (list && fgets(line, sizeof(line), list)) {
        char *rest = line, *name = strsep(&rest, "\t"), *endings = strrchr(rest ? rest : line, '\t');
        if (!strcmp(name, kind) && endings) {
            char *all = need(malloc(strlen(endings) + 2));
            *endings = ' ';
            endings[strcspn(endings, "\n")] = ' ';
            strcpy(all, endings);
            fclose(list);
            return all;
        }
    }
    exit(refuse("There is no such kind of file."));
}

static bool has_ending(const char *endings, const char *path)
{
    char word[24];
    const char *ending = ending_of(path);
    if (endings == NULL) {
        return true;
    }
    if (*ending == 0 || strlen(ending) > sizeof(word) - 3) {
        return false;
    }
    snprintf(word, sizeof(word), " %s ", ending);
    return strcasestr(endings, word) != NULL;
}

static const char *below(const char *path, const char *folder)
{
    size_t length = strlen(folder);
    if (length == 0) {
        return path;
    }
    if (strncmp(path, folder, length) || (path[length] && path[length] != '/')) {
        return NULL;
    }
    return path + length + (path[length] == '/');
}

static size_t to_letters(unsigned int code, char *to)
{
    if (code < 0x80) {
        to[0] = code;
        return 1;
    }
    if (code < 0x800) {
        to[0] = 0xc0 | code >> 6;
        to[1] = 0x80 | (code & 0x3f);
        return 2;
    }
    if (code < 0x10000) {
        to[0] = 0xe0 | code >> 12;
        to[1] = 0x80 | (code >> 6 & 0x3f);
        to[2] = 0x80 | (code & 0x3f);
        return 3;
    }
    to[0] = 0xf0 | code >> 18;
    to[1] = 0x80 | (code >> 12 & 0x3f);
    to[2] = 0x80 | (code >> 6 & 0x3f);
    to[3] = 0x80 | (code & 0x3f);
    return 4;
}

static bool is_safe(const char *path)
{
    for (const char *part = path; part; part = strchr(part, '/')) {
        part += *part == '/';
        size_t length = strcspn(part, "/");
        if (length == 0 || (length == 1 && *part == '.') || (length == 2 && !strncmp(part, "..", 2))) {
            return false;
        }
    }
    return true;
}

static char *windows_path(const unsigned char *text, size_t letters)
{
    char *path = need(malloc(letters * 4 + 1));
    size_t length = 0;
    for (size_t i = 0; i < letters; i++) {
        unsigned int code = text[2 * i] | text[2 * i + 1] << 8;
        if (code == 0) {
            break;
        }
        if (code >= 0xd800 && code < 0xdc00 && i + 1 < letters) {
            unsigned int low = text[2 * i + 2] | text[2 * i + 3] << 8;
            if (low >= 0xdc00 && low < 0xe000) {
                code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
                i++;
            }
        }
        length += to_letters(code == '\\' ? '/' : code < 32 ? '?' : code, path + length);
    }
    path[length] = 0;
    if (length > 3 && path[1] == ':' && path[2] == '/') {
        memmove(path, path + 3, length - 2);
        if (is_safe(path)) {
            return path;
        }
    }
    free(path);
    return NULL;
}

static bool is_in_bin(const char *path) { return !strncasecmp(path, "$Recycle.Bin/", 13); }

static void read_bin_name(TSK_FS_FILE *file, const char *path)
{
    unsigned char data[28 + 65536];
    ssize_t length = tsk_fs_file_read(file, 0, (char *)data, sizeof(data), TSK_FS_FILE_READ_FLAG_NONE);
    if (length < 32 || data[0] < 1 || data[0] > 2) {
        return;
    }
    size_t start = data[0] == 1 ? 24 : 28;
    char *before = windows_path(data + start, (length - start) / 2);
    if (before == NULL) {
        return;
    }
    bin_names = need(realloc(bin_names, (bin_count + 1) * sizeof(*bin_names)));
    char *there = need(strdup(path));
    strrchr(there, '/')[2] = 'R';
    bin_names[bin_count++] = (struct bin_name){there, before};
}

struct pieces {
    long long all, taken;
};

static TSK_WALK_RET_ENUM count_piece(TSK_FS_FILE *file, TSK_OFF_T offset, TSK_DADDR_T address, char *data, size_t length,
    TSK_FS_BLOCK_FLAG_ENUM flags, void *to)
{
    struct pieces *pieces = to;
    (void)file, (void)offset, (void)address, (void)data, (void)length;
    if (flags & TSK_FS_BLOCK_FLAG_RAW) {
        pieces->all++;
        pieces->taken += (flags & TSK_FS_BLOCK_FLAG_ALLOC) != 0;
    }
    return TSK_WALK_CONT;
}

static bool is_erased(TSK_FS_FILE *file)
{
    static char data[SAMPLE];
    ssize_t length = tsk_fs_file_read(file, 0, data, sizeof(data), TSK_FS_FILE_READ_FLAG_NONE);
    return length <= 0 || (data[0] == 0 && !memcmp(data, data + 1, length - 1));
}

static void tell_found(void)
{
    static double told;
    if (seconds() - told >= TELL_SECONDS) {
        told = seconds();
        printf("progress\t\t%zu files found so far\n", file_count);
        fflush(stdout);
    }
}

static bool is_old_name(const TSK_FS_FILE *file)
{
    if (!TSK_FS_TYPE_ISNTFS(file->fs_info->ftype)) {
        return false;
    }
    unsigned int then = file->name->meta_seq, now = file->meta->seq;
    return now != then && now != then + 1;
}

static TSK_WALK_RET_ENUM look_at(TSK_FS_FILE *file, const char *folder, void *nothing)
{
    char path[PATH_MAX];
    (void)nothing;
    tell_found();
    const TSK_FS_NAME *name = file->name;
    if (name == NULL || file->meta == NULL || name->name == NULL || TSK_FS_ISDOT(name->name) || file->meta->size <= 0 ||
        file->meta->type != TSK_FS_META_TYPE_REG) {
        return TSK_WALK_CONT;
    }
    const char *orphan = below(folder, "$OrphanFiles");
    if (orphan) {
        snprintf(path, sizeof(path), NO_FOLDER "/%s%s", orphan, name->name);
    } else {
        snprintf(path, sizeof(path), "%s%s", folder, name->name);
    }
    for (char *letter = path; *letter; letter++) {
        *letter = iscntrl((unsigned char)*letter) ? '?' : *letter;
    }
    bool deleted = name->flags & TSK_FS_NAME_FLAG_UNALLOC;
    if ((!deleted && !is_in_bin(path)) || !is_safe(path)) {
        return TSK_WALK_CONT;
    }
    if (deleted && ((file->meta->flags & TSK_FS_META_FLAG_ALLOC) || is_old_name(file))) {
        gone_count++;
        return TSK_WALK_CONT;
    }
    if (is_in_bin(path) && !strncasecmp(name->name, "$I", 2)) {
        read_bin_name(file, path);
        return TSK_WALK_CONT;
    }
    struct pieces pieces = {0};
    bool can_be_read = tsk_fs_file_walk(file, TSK_FS_FILE_WALK_FLAG_AONLY, count_piece, &pieces) == 0;
    tsk_error_reset();
    if (!can_be_read || (deleted && pieces.all && pieces.taken == pieces.all) || (looks_for_zeros && is_erased(file))) {
        gone_count++;
        return TSK_WALK_CONT;
    }
    if (file_count == MOST_FILES) {
        return TSK_WALK_STOP;
    }
    if (file_count == file_room) {
        file_room = file_room ? file_room * 2 : 1024;
        files = need(realloc(files, file_room * sizeof(*files)));
    }
    files[file_count++] = (struct file){need(strdup(path)), file->meta->addr, file->meta->size, file->meta->mtime, deleted && pieces.taken};
    return TSK_WALK_CONT;
}

static void name_like_before(void)
{
    for (size_t i = 0; i < file_count; i++) {
        for (size_t j = 0; j < bin_count && is_in_bin(files[i].path); j++) {
            const char *rest = below(files[i].path, bin_names[j].there);
            if (rest) {
                char *path;
                need(asprintf(&path, "%s%s%s", bin_names[j].before, *rest ? "/" : "", rest) < 0 ? NULL : path);
                free(files[i].path);
                files[i].path = path;
                break;
            }
        }
    }
}

static int by_path(const void *one, const void *other)
{
    const struct file *left = one, *right = other;
    int order = strcmp(left->path, right->path);
    return order ? order : (left->number > right->number) - (left->number < right->number);
}

static char *numbered(const char *path, int number)
{
    const char *ending = ending_of(path);
    int stem = (int)strlen(path) - (*ending ? (int)strlen(ending) + 1 : 0);
    char *name;
    return need(asprintf(&name, "%.*s (%d)%s", stem, path, number, path + stem) < 0 ? NULL : name);
}

static void write_index(FILE *index)
{
    int number = 1;
    qsort(files, file_count, sizeof(*files), by_path);
    for (size_t i = 0; i < file_count; i++) {
        bool same = i && !strcmp(files[i].path, files[i - 1].path);
        if (same && files[i].number == files[i - 1].number) {
            continue;
        }
        number = same ? number + 1 : 1;
        char *name = same ? numbered(files[i].path, number) : files[i].path;
        fprintf(index, "%llu\t%lld\t%lld\t%d\t%s\n", (unsigned long long)files[i].number, files[i].bytes, files[i].changed,
            files[i].partly, name);
    }
}

static TSK_FS_INFO *open_system(const char *device)
{
    TSK_IMG_INFO *image = tsk_img_open_utf8_sing(device, TSK_IMG_TYPE_RAW, 0);
    return image ? tsk_fs_open_img(image, 0, TSK_FS_TYPE_DETECT) : NULL;
}

static int find(const char *device, const char *place)
{
    TSK_FS_INFO *system = open_system(device);
    FILE *index = fopen(place, "we");
    if (system == NULL || index == NULL) {
        return refuse("unknown");
    }
    TSK_FS_DIR_WALK_FLAG_ENUM flags = TSK_FS_DIR_WALK_FLAG_ALLOC | TSK_FS_DIR_WALK_FLAG_UNALLOC | TSK_FS_DIR_WALK_FLAG_RECURSE;
    bool complete = tsk_fs_dir_walk(system, system->root_inum, flags, look_at, NULL) == 0;
    if (!complete && file_count == 0) {
        return refuse("unreadable");
    }
    name_like_before();
    write_index(index);
    if (fclose(index)) {
        return refuse("The memory of the rescue system is full. Restart it and try again.");
    }
    printf("found\t%zu\t%zu\t%s\n", file_count, gone_count, file_count == MOST_FILES ? "more" : complete ? "all" : "partly");
    return 0;
}

static void read_index(const char *place, const char *endings)
{
    char *line = NULL;
    size_t room = 0;
    FILE *index = fopen(place, "re");
    if (index == NULL) {
        exit(refuse("Look for the deleted files first."));
    }
    while (getline(&line, &room, index) > 0) {
        unsigned long long number;
        struct file file = {0};
        int partly, at = 0;
        line[strcspn(line, "\n")] = 0;
        if (sscanf(line, "%llu\t%lld\t%lld\t%d%n", &number, &file.bytes, &file.changed, &partly, &at) != 4 ||
            !has_ending(endings, line + at + 1)) {
            continue;
        }
        if (file_count == file_room) {
            file_room = file_room ? file_room * 2 : 1024;
            files = need(realloc(files, file_room * sizeof(*files)));
        }
        file.number = number;
        file.partly = partly;
        file.path = need(strdup(line + at + 1));
        files[file_count++] = file;
    }
    fclose(index);
}

static int by_name(const void *one, const void *other) { return strcmp(*(char *const *)one, *(char *const *)other); }

static int list(const char *folder)
{
    char **folders = need(calloc(file_count + 1, sizeof(*folders)));
    size_t count = 0;
    for (size_t i = 0; i < file_count; i++) {
        const char *rest = below(files[i].path, folder);
        if (rest == NULL || *rest == 0) {
            continue;
        }
        if (strchr(rest, '/')) {
            folders[count++] = need(strndup(rest, strcspn(rest, "/")));
            continue;
        }
        printf("file\t");
        write_word(stdout, rest);
        printf("\t%lld\t%s\n", files[i].bytes, files[i].partly ? "partly" : "whole");
    }
    qsort(folders, count, sizeof(*folders), by_name);
    for (size_t i = 0, first = 0; i < count; i++) {
        if (i + 1 == count || strcmp(folders[i], folders[i + 1])) {
            printf("folder\t");
            write_word(stdout, folders[i]);
            printf("\t0\t%zu\n", i + 1 - first);
            first = i + 1;
        }
    }
    printf("listed\n");
    return 0;
}

static void skip(const char *path, const char *reason)
{
    printf("skipped\t");
    write_word(stdout, path);
    printf("\t%s\n", reason);
}

static bool is_not_allowed(char letter) { return strchr("<>:\"|?*\\", letter) != NULL; }

static void make_allowed(char *path)
{
    for (; *path; path++) {
        *path = is_not_allowed(*path) ? '_' : *path;
    }
}

static bool make_folders(char *path, size_t top)
{
    for (char *slash = strchr(path + top + 1, '/'); slash; slash = strchr(slash + 1, '/')) {
        *slash = 0;
        bool made = mkdir(path, 0777) == 0 || errno == EEXIST;
        *slash = '/';
        if (!made) {
            return false;
        }
    }
    return true;
}

static int create(const char *target, const char *name)
{
    char *path;
    need(asprintf(&path, "%s/%s", target, name) < 0 ? NULL : path);
    int file = -1;
    for (int number = 2, tries = 0; tries < 10000; tries++) {
        if (make_folders(path, strlen(target))) {
            file = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
        }
        if (file >= 0 || errno == ENOSPC || errno == EROFS || errno == EIO) {
            break;
        }
        char *next;
        if (errno == EINVAL) {
            next = need(strdup(path));
            make_allowed(next + strlen(target));
            if (!strcmp(next, path)) {
                free(next);
                break;
            }
        } else if (errno == EEXIST) {
            char *whole;
            need(asprintf(&whole, "%s/%s", target, name) < 0 ? NULL : whole);
            if (strpbrk(path + strlen(target), "<>:\"|?*\\") == NULL) {
                make_allowed(whole + strlen(target));
            }
            next = numbered(whole, number++);
            free(whole);
        } else {
            break;
        }
        free(path);
        path = next;
    }
    int error = errno;
    free(path);
    errno = error;
    return file;
}

static void tell_done(long long bytes, size_t count, const char *path, bool now)
{
    static double told;
    if (now || seconds() - told >= TELL_SECONDS) {
        told = seconds();
        printf("done\t%lld\t%zu\t", bytes, count);
        write_word(stdout, path);
        putchar('\n');
        fflush(stdout);
    }
}

static bool write_all(int to, const char *data, size_t length)
{
    while (length) {
        ssize_t written = write(to, data, length);
        if (written < 0 && errno == EINTR) {
            continue;
        }
        if (written <= 0) {
            return false;
        }
        data += written;
        length -= written;
    }
    return true;
}

static const char *save_file(TSK_FS_INFO *system, const struct file *file, const char *target, long long before, size_t count)
{
    static char data[PIECE];
    const char *problem = NULL;
    TSK_FS_FILE *from = tsk_fs_file_open_meta(system, NULL, file->number);
    int to = from ? create(target, file->path) : -1;
    if (from == NULL) {
        return "It cannot be read any more.";
    }
    if (to < 0) {
        is_full = errno == ENOSPC || errno == EROFS || errno == EIO;
        problem = "The target does not take a file with this name.";
    }
    for (long long at = 0; !problem && at < file->bytes && !stopped;) {
        size_t piece = file->bytes - at < PIECE ? file->bytes - at : PIECE;
        ssize_t length = tsk_fs_file_read(from, at, data, piece, TSK_FS_FILE_READ_FLAG_NONE);
        if (length <= 0) {
            problem = "Only its beginning can be read.";
        } else if (!write_all(to, data, length)) {
            is_full = errno != EFBIG;
            problem = "It is too large for the file system of the target.";
        } else {
            at += length;
            tell_done(before + at, count, file->path, false);
        }
    }
    if (to >= 0) {
        struct timespec times[2] = {{.tv_nsec = UTIME_OMIT}, {.tv_sec = file->changed}};
        futimens(to, times);
        if (close(to) && !problem) {
            is_full = true;
        }
    }
    tsk_fs_file_close(from);
    tsk_error_reset();
    return problem;
}

static void stop(int signal)
{
    (void)signal;
    stopped = 1;
}

static bool is_wanted(const struct file *file, char **folders, int count)
{
    for (int i = 0; i < count; i++) {
        if (below(file->path, folders[i])) {
            return true;
        }
    }
    return false;
}

static int save(const char *device, const char *target, char **folders, int count)
{
    long long all = 0, done = 0;
    size_t wanted = 0, saved = 0, skipped = 0, partly = 0;
    struct sigaction action = {.sa_handler = stop};
    sigaction(SIGTERM, &action, NULL);
    sigaction(SIGINT, &action, NULL);
    for (size_t i = 0; i < file_count; i++) {
        if (is_wanted(&files[i], folders, count)) {
            files[wanted++] = files[i];
            all += files[i].bytes;
        }
    }
    printf("total\t%lld\t%zu\n", all, wanted);
    fflush(stdout);
    TSK_FS_INFO *system = open_system(device);
    if (system == NULL) {
        return refuse("The volume cannot be read any more. Is its disk still connected?");
    }
    for (size_t i = 0; i < wanted && !stopped; i++) {
        const char *problem = save_file(system, &files[i], target, done, saved);
        if (is_full) {
            tell_done(done, saved, files[i].path, true);
            return refuse("The target is full or cannot be written any more. Choose another one.");
        }
        done += files[i].bytes;
        if (stopped) {
            break;
        }
        if (problem) {
            skip(files[i].path, problem);
            skipped++;
        } else {
            saved++;
            partly += files[i].partly;
        }
        tell_done(done, saved, files[i].path, false);
    }
    tell_done(done, saved, "", true);
    if (partly) {
        printf("partly\t%zu\n", partly);
    }
    printf("%s\t%zu\t%zu\n", stopped ? "stopped" : "finished", saved, skipped);
    return 0;
}

static int usage(void)
{
    fprintf(stderr, "rescue-deleted find DEVICE INDEX [zeros]\n"
                    "rescue-deleted list INDEX KIND FOLDER\n"
                    "rescue-deleted save DEVICE INDEX KIND TARGET PATH...\n"
                    "The kinds are all and those of " KINDS ".\n");
    return 1;
}

int main(int count, char **arguments)
{
    const char *word = count > 1 ? arguments[1] : "";
    if (!strcmp(word, "find") && count >= 4) {
        looks_for_zeros = count > 4;
        return find(arguments[2], arguments[3]);
    }
    if (!strcmp(word, "list") && count == 5) {
        read_index(arguments[2], strcmp(arguments[3], "all") ? endings_of_kind(arguments[3]) : NULL);
        return list(arguments[4]);
    }
    if (!strcmp(word, "save") && count >= 7) {
        read_index(arguments[3], strcmp(arguments[4], "all") ? endings_of_kind(arguments[4]) : NULL);
        return save(arguments[2], arguments[5], arguments + 6, count - 6);
    }
    return usage();
}
