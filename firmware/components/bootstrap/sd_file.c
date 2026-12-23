#include "sd_file.h"

#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

const char *sd_file_read(const char *path, char *buffer, size_t capacity, size_t *length)
{
    int file = open(path, O_RDONLY);
    if (file < 0) {
        return errno == ENOENT ? "it is not on the SD card" : "the SD card cannot be read";
    }
    *length = 0;
    ssize_t count;
    while ((count = read(file, buffer + *length, capacity - *length)) > 0) {
        *length += (size_t)count;
    }
    close(file);
    if (count < 0) {
        return "the SD card cannot be read";
    }
    if (*length == capacity) {
        return "the file is too long";
    }
    buffer[*length] = '\0';
    return NULL;
}
