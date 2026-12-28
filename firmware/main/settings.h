#pragma once

#include <stdbool.h>
#include <stddef.h>

void settings_init(void);
bool settings_load(const char *key, void *data, size_t size);
void settings_save(const char *key, const void *data, size_t size);
