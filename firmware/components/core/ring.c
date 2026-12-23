#include "ring.h"

#include <assert.h>
#include <string.h>

static size_t smaller(size_t a, size_t b)
{
    return a < b ? a : b;
}

void ring_init(ring_t *ring, uint8_t *storage, size_t capacity)
{
    *ring = (ring_t){.data = storage, .capacity = capacity};
}

void ring_clear(ring_t *ring)
{
    ring->head = 0;
    ring->count = 0;
}

size_t ring_free(const ring_t *ring)
{
    return ring->capacity - ring->count;
}

void ring_write(ring_t *ring, const uint8_t *data, size_t length)
{
    assert(length <= ring_free(ring));
    size_t tail = (ring->head + ring->count) % ring->capacity;
    size_t first = smaller(length, ring->capacity - tail);
    memcpy(ring->data + tail, data, first);
    memcpy(ring->data, data + first, length - first);
    ring->count += length;
}

size_t ring_read(ring_t *ring, uint8_t *data, size_t length)
{
    length = smaller(length, ring->count);
    size_t first = smaller(length, ring->capacity - ring->head);
    memcpy(data, ring->data + ring->head, first);
    memcpy(data + first, ring->data, length - first);
    ring->head = (ring->head + length) % ring->capacity;
    ring->count -= length;
    return length;
}
