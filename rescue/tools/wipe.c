#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/random.h>
#include <time.h>
#include <unistd.h>

#define CHUNK (4 << 20)
#define PIECE (64 << 10)
#define SAMPLE 4096
#define SAMPLES 1000
#define SAMPLE_SECONDS 60
#define GONE 2

static double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static uint64_t size_of(int disk)
{
    uint64_t size = 0;
    return ioctl(disk, BLKGETSIZE64, &size) ? 0 : size;
}

static void *room(size_t size)
{
    void *data = aligned_alloc(SAMPLE, size);
    if (data == NULL) {
        exit(1);
    }
    memset(data, 0, size);
    return data;
}

static bool put(int disk, const void *data, size_t length, uint64_t at)
{
    size_t done = 0;
    while (done < length) {
        ssize_t written = pwrite(disk, (const char *)data + done, length - done, at + done);
        if (written < 0 && errno == EINTR) {
            continue;
        }
        if (written <= 0) {
            return false;
        }
        done += written;
    }
    return true;
}

static size_t put_pieces(int disk, const void *data, size_t length, uint64_t at)
{
    size_t bad = 0;
    for (size_t from = 0; from < length; from += PIECE) {
        size_t piece = length - from < PIECE ? length - from : PIECE;
        if (!put(disk, data, piece, at + from)) {
            bad += piece;
        }
    }
    return bad;
}

static void tell(uint64_t done, uint64_t size, double speed, uint64_t bad)
{
    printf("done\t%" PRIu64 "\t%.0f\t%.0f\t%" PRIu64 "\n", done, speed, speed > 0 ? (size - done) / speed : 0, bad);
    fflush(stdout);
}

static int overwrite(int disk, uint64_t size)
{
    const void *zeros = room(CHUNK);
    uint64_t bad = 0, told = 0;
    double before = seconds(), speed = 0;
    for (uint64_t at = 0; at < size; at += CHUNK) {
        size_t length = size - at < CHUNK ? size - at : CHUNK;
        if (!put(disk, zeros, length, at)) {
            if (size_of(disk) != size || errno == ENODEV || errno == ENXIO) {
                return GONE;
            }
            bad += put_pieces(disk, zeros, length, at);
        }
        double now = seconds();
        if (now - before >= 1) {
            double current = (at + length - told) / (now - before);
            speed = speed > 0 ? (speed * 7 + current) / 8 : current;
            told = at + length;
            before = now;
            tell(told, size, speed, bad);
        }
    }
    if (fsync(disk)) {
        return size_of(disk) == size ? 1 : GONE;
    }
    tell(size, size, 0, bad);
    return 0;
}

static uint64_t mark_of(const uint64_t *data)
{
    uint64_t mark = 0;
    bool plain = true;
    for (size_t i = 0; i < SAMPLE / sizeof(*data); i++) {
        plain &= data[i] == data[0];
        mark = (mark ^ data[i]) * 0x9e3779b97f4a7c15u;
        mark ^= mark >> 31;
    }
    return plain ? 0 : mark | 1;
}

static int remember(int disk, uint64_t size, const char *path)
{
    uint64_t *data = room(SAMPLE);
    double until = seconds() + SAMPLE_SECONDS;
    FILE *file = fopen(path, "we");
    if (file == NULL) {
        return 1;
    }
    for (int i = 0; i < SAMPLES && seconds() < until; i++) {
        uint64_t place, mark;
        if (getrandom(&place, sizeof(place), 0) != sizeof(place)) {
            return 1;
        }
        place = i < SAMPLES / 4 ? (uint64_t)i * SAMPLE : place % (size / SAMPLE) * SAMPLE;
        if (pread(disk, data, SAMPLE, place) == SAMPLE && (mark = mark_of(data))) {
            fprintf(file, "%" PRIu64 " %" PRIu64 "\n", place, mark);
        }
    }
    return fclose(file) ? 1 : 0;
}

static int compare(int disk, const char *path)
{
    uint64_t *data = room(SAMPLE), place, mark;
    unsigned looked = 0, same = 0, unreadable = 0;
    FILE *file = fopen(path, "re");
    if (file == NULL) {
        return 1;
    }
    while (fscanf(file, "%" SCNu64 " %" SCNu64, &place, &mark) == 2) {
        looked++;
        if (pread(disk, data, SAMPLE, place) != SAMPLE) {
            unreadable++;
        } else {
            same += mark_of(data) == mark;
        }
    }
    printf("compared\t%u\t%u\t%u\n", looked, same, unreadable);
    return 0;
}

int main(int count, char **arguments)
{
    bool writes = count == 3 && !strcmp(arguments[1], "overwrite");
    if (!writes && (count != 4 || (strcmp(arguments[1], "remember") && strcmp(arguments[1], "compare")))) {
        fprintf(stderr, "rescue-wipe overwrite DISK         writes zeros over all of the disk\n"
                        "rescue-wipe remember DISK FILE     notes what is at some places of it\n"
                        "rescue-wipe compare DISK FILE      tells how much of that is still there\n");
        return 1;
    }
    int disk = open(arguments[2], (writes ? O_WRONLY | O_EXCL : O_RDONLY) | O_DIRECT | O_CLOEXEC);
    uint64_t size = disk < 0 ? 0 : size_of(disk);
    if (size < SAMPLE) {
        return GONE;
    }
    if (writes) {
        return overwrite(disk, size);
    }
    return arguments[1][0] == 'r' ? remember(disk, size, arguments[3]) : compare(disk, arguments[3]);
}
