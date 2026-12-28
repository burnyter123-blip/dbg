#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

static inline double seconds(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / 1e9;
}

static inline int refuse(const char *words)
{
    printf("error\t%s\n", words);
    return 1;
}

static inline void put_escaped(const char *text)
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

static inline void tell_skipped(const char *path, const char *reason)
{
    printf("skipped\t");
    put_escaped(path);
    printf("\t%s\n", reason);
    fflush(stdout);
}

static inline void tell_done(long long bytes, long long files, const char *path, bool now)
{
    static double told;
    if (now || seconds() - told >= .5) {
        told = seconds();
        printf("done\t%lld\t%lld\t", bytes, files);
        put_escaped(path);
        putchar('\n');
        fflush(stdout);
    }
}

static inline bool write_all(int file, const char *data, size_t length)
{
    while (length) {
        ssize_t written = write(file, data, length);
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

static inline bool is_locked(const char *path)
{
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    int file = open(path, O_RDONLY | O_CLOEXEC);
    bool locked = file >= 0 && fcntl(file, F_OFD_GETLK, &lock) == 0 && lock.l_type != F_UNLCK;
    close(file);
    return locked;
}
