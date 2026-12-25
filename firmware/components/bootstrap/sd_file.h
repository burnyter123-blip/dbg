#pragma once

#include <stddef.h>

const char *sd_file_read(const char *path, char *buffer, size_t capacity, size_t *length);
