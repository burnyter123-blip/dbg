#pragma once

#include <stddef.h>
#include <stdint.h>

#define DISC_NOT_SUPPORTED (-1)
#define DISC_BAD_FIELD (-2)

int disc_command(const uint8_t command[16], uint32_t blocks, uint8_t *answer, size_t capacity);
