#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define FRAME_HEADER_SIZE 2
#define FRAME_MAX_PAYLOAD 4096

typedef struct {
    size_t received;
    size_t length;
    char payload[FRAME_MAX_PAYLOAD + 1];
} frame_reader_t;

typedef enum {
    FRAME_INCOMPLETE,
    FRAME_COMPLETE,
    FRAME_INVALID,
} frame_result_t;

void frame_reader_reset(frame_reader_t *reader);
size_t frame_reader_wanted(const frame_reader_t *reader);
frame_result_t frame_reader_feed(frame_reader_t *reader, const uint8_t *data, size_t length);

void frame_write_header(uint8_t header[FRAME_HEADER_SIZE], size_t length);
