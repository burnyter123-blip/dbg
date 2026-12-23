#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Control messages: u16 big endian length, then that many bytes of JSON. */

#define FRAME_HEADER_SIZE 2
#define FRAME_MAX_PAYLOAD 4096

typedef struct {
    size_t received;
    size_t length;
    /* One more byte, so that the payload can be used as a string. */
    char payload[FRAME_MAX_PAYLOAD + 1];
} frame_reader_t;

typedef enum {
    FRAME_INCOMPLETE,
    FRAME_COMPLETE,
    /* The length is out of range: the stream cannot be read any further. */
    FRAME_INVALID,
} frame_result_t;

void frame_reader_reset(frame_reader_t *reader);
/* Number of bytes the current message still needs, as far as is known. */
size_t frame_reader_wanted(const frame_reader_t *reader);
/* Takes at most frame_reader_wanted() bytes. After FRAME_COMPLETE, call
 * frame_reader_reset() before the next message. */
frame_result_t frame_reader_feed(frame_reader_t *reader, const uint8_t *data, size_t length);

void frame_write_header(uint8_t header[FRAME_HEADER_SIZE], size_t length);
