#pragma once

#include <stddef.h>

/* Reads a whole file of at most capacity - 1 bytes and terminates it. Returns
 * NULL, or why it failed. */
const char *sd_file_read(const char *path, char *buffer, size_t capacity, size_t *length);
