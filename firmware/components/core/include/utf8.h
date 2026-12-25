#pragma once

#include <stdbool.h>
#include <stdint.h>

bool utf8_next(const char **text, uint32_t *character);
