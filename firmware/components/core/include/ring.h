#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t *data;
    size_t capacity;
    size_t head;
    size_t count;
} ring_t;

void ring_init(ring_t *ring, uint8_t *storage, size_t capacity);
void ring_clear(ring_t *ring);
size_t ring_free(const ring_t *ring);
/* The caller checks ring_free() first; writing more than fits is a bug. */
void ring_write(ring_t *ring, const uint8_t *data, size_t length);
size_t ring_read(ring_t *ring, uint8_t *data, size_t length);
