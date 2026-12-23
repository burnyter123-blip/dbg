#include "frame.h"

#include <assert.h>
#include <string.h>

void frame_reader_reset(frame_reader_t *reader)
{
    reader->received = 0;
    reader->length = 0;
}

size_t frame_reader_wanted(const frame_reader_t *reader)
{
    if (reader->received < FRAME_HEADER_SIZE) {
        return FRAME_HEADER_SIZE - reader->received;
    }
    return FRAME_HEADER_SIZE + reader->length - reader->received;
}

frame_result_t frame_reader_feed(frame_reader_t *reader, const uint8_t *data, size_t length)
{
    assert(length <= frame_reader_wanted(reader));
    if (reader->received < FRAME_HEADER_SIZE) {
        for (size_t i = 0; i < length; i++) {
            reader->length = reader->length << 8 | data[i];
        }
        reader->received += length;
        if (reader->received < FRAME_HEADER_SIZE) {
            return FRAME_INCOMPLETE;
        }
        bool valid = reader->length > 0 && reader->length <= FRAME_MAX_PAYLOAD;
        return valid ? FRAME_INCOMPLETE : FRAME_INVALID;
    }
    memcpy(reader->payload + reader->received - FRAME_HEADER_SIZE, data, length);
    reader->received += length;
    if (frame_reader_wanted(reader) > 0) {
        return FRAME_INCOMPLETE;
    }
    reader->payload[reader->length] = '\0';
    return FRAME_COMPLETE;
}

void frame_write_header(uint8_t header[FRAME_HEADER_SIZE], size_t length)
{
    assert(length > 0 && length <= FRAME_MAX_PAYLOAD);
    header[0] = (uint8_t)(length >> 8);
    header[1] = (uint8_t)length;
}
