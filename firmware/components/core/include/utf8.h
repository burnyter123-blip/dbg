#pragma once

#include <stdbool.h>
#include <stdint.h>

/* Reads one character of a terminated string and moves on. False if the bytes
 * are not valid UTF-8. Do not call it at the end of the string. */
bool utf8_next(const char **text, uint32_t *character);
