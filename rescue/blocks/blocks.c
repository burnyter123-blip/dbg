/*
 * What rescue-clone needs and ddrescue does not have.
 *
 * rescue-blocks map SIZE FILE     reads lines of START LENGTH and writes the map
 *                                 of ddrescue that has them; says their bytes
 * rescue-blocks compare SOURCE TARGET MAP...
 *                                 compares what the maps call copied, and says
 *                                 compared BYTES twice a second, then
 *                                 differ PLACES BYTES, or unreadable NAME
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/fs.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define BLOCK 4096
#define PIECE (4 << 20)

struct range {
    long long start, end;
};

static int by_start(const void *one, const void *other)
{
    long long a = ((const struct range *)one)->start, b = ((const struct range *)other)->start;
    return (a > b) - (a < b);
}

static struct range *read_ranges(long long size, size_t *count)
{
    struct range *ranges = NULL;
    size_t room = 0;
    char line[256], *next;
    while (fgets(line, sizeof(line), stdin)) {
        long long start = strtoll(line, &next, 0), end = start + strtoll(next, NULL, 0);
        end = (end + BLOCK - 1) / BLOCK * BLOCK;
        if (*count == room) {
            room = room ? room * 2 : 1024;
            ranges = realloc(ranges, room * sizeof(*ranges));
        }
        ranges[*count] = (struct range){start / BLOCK * BLOCK, end < size ? end : size};
        *count += ranges[*count].start < ranges[*count].end;
    }
    return ranges;
}

static size_t join(struct range *ranges, size_t count)
{
    size_t kept = 0;
    qsort(ranges, count, sizeof(*ranges), by_start);
    for (size_t i = 0; i < count; i++) {
        if (kept && ranges[i].start <= ranges[kept - 1].end) {
            long long end = ranges[i].end, before = ranges[kept - 1].end;
            ranges[kept - 1].end = end > before ? end : before;
        } else {
            ranges[kept++] = ranges[i];
        }
    }
    return kept;
}

static int write_map(long long size, const char *path)
{
    size_t count = 0;
    struct range *ranges = read_ranges(size, &count);
    long long at = 0, bytes = 0;
    FILE *map = fopen(path, "we");
    if (map == NULL) {
        return 1;
    }
    count = join(ranges, count);
    fprintf(map, "0x0 +\n");
    for (size_t i = 0; i < count; i++) {
        if (ranges[i].start > at) {
            fprintf(map, "0x%llx 0x%llx ?\n", at, ranges[i].start - at);
        }
        at = ranges[i].end;
        bytes += at - ranges[i].start;
        fprintf(map, "0x%llx 0x%llx +\n", ranges[i].start, at - ranges[i].start);
    }
    if (at < size) {
        fprintf(map, "0x%llx 0x%llx ?\n", at, size - at);
    }
    printf("%lld\n", bytes);
    return fclose(map) != 0;
}

static struct {
    const char *name[2];
    int file[2];
    char *data[2];
    long long compared, differ;
    int places;
    double told;
} disks;

static void tell(bool now)
{
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    double seconds = time.tv_sec + time.tv_nsec / 1e9;
    if (now || seconds - disks.told >= .5) {
        disks.told = seconds;
        printf("compared %lld\n", disks.compared);
        fflush(stdout);
    }
}

/* Read again from the disk, and not from memory. The source is read in the same
 * sectors as by ddrescue, because next to them there can be one that is bad. */
static bool open_disk(int number, const char *name)
{
    int file = disks.file[number] = open(name, O_RDONLY | O_CLOEXEC | (number == 0 ? O_DIRECT : 0));
    disks.name[number] = name;
    disks.data[number] = aligned_alloc(BLOCK, PIECE);
    fsync(file);
    ioctl(file, BLKFLSBUF, 0);
    posix_fadvise(file, 0, 0, POSIX_FADV_DONTNEED);
    posix_fadvise(file, 0, 0, POSIX_FADV_SEQUENTIAL);
    return file >= 0;
}

static bool read_piece(int number, long long at, int length)
{
    int got = 0;
    while (got < length) {
        ssize_t more = pread(disks.file[number], disks.data[number] + got, length - got, at + got);
        if (more <= 0) {
            printf("unreadable %s\n", disks.name[number]);
            return false;
        }
        got += more;
    }
    posix_fadvise(disks.file[number], at, length, POSIX_FADV_DONTNEED);
    return true;
}

static void count_differences(int length)
{
    bool before = false;
    for (int at = 0; at < length; at += BLOCK) {
        int size = length - at < BLOCK ? length - at : BLOCK;
        bool differs = memcmp(disks.data[0] + at, disks.data[1] + at, size) != 0;
        disks.differ += differs ? size : 0;
        disks.places += differs && !before;
        before = differs;
    }
}

static bool compare_range(struct range range)
{
    for (long long at = range.start; at < range.end; at += PIECE) {
        int length = range.end - at < PIECE ? range.end - at : PIECE;
        /* Both disks read at the same time. */
        readahead(disks.file[1], at, length);
        if (!read_piece(0, at, length) || !read_piece(1, at, length)) {
            return false;
        }
        if (memcmp(disks.data[0], disks.data[1], length)) {
            count_differences(length);
        }
        disks.compared += length;
        tell(false);
    }
    return true;
}

static bool compare_map(const char *path)
{
    char line[256], state;
    long long start, length;
    bool good = true;
    FILE *map = fopen(path, "re");
    while (map && good && fgets(line, sizeof(line), map)) {
        if (sscanf(line, "%lli %lli %c", &start, &length, &state) == 3 && state == '+') {
            good = compare_range((struct range){start, start + length});
        }
    }
    if (map) {
        fclose(map);
    }
    return map && good;
}

static int compare(char **arguments, int count)
{
    for (int i = 0; i < 2; i++) {
        if (!open_disk(i, arguments[i])) {
            printf("unreadable %s\n", arguments[i]);
            return 1;
        }
    }
    for (int i = 2; i < count; i++) {
        if (!compare_map(arguments[i])) {
            return 1;
        }
    }
    tell(true);
    printf("differ %d %lld\n", disks.places, disks.differ);
    return 0;
}

int main(int count, char **arguments)
{
    if (count == 4 && !strcmp(arguments[1], "map")) {
        return write_map(atoll(arguments[2]), arguments[3]);
    }
    if (count > 4 && !strcmp(arguments[1], "compare")) {
        return compare(arguments + 2, count - 2);
    }
    fprintf(stderr, "rescue-blocks map SIZE FILE\nrescue-blocks compare SOURCE TARGET MAP...\n");
    return 1;
}
