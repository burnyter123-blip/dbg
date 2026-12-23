#include "check.h"
#include "frame.h"
#include "medium.h"
#include "utf8.h"

static frame_reader_t reader;

static frame_result_t feed(const uint8_t *data, size_t length, size_t step)
{
    size_t offset = 0;
    frame_result_t result = FRAME_INCOMPLETE;
    while (offset < length && result == FRAME_INCOMPLETE) {
        size_t piece = frame_reader_wanted(&reader);
        piece = piece < step ? piece : step;
        piece = piece < length - offset ? piece : length - offset;
        result = frame_reader_feed(&reader, data + offset, piece);
        offset += piece;
    }
    return result;
}

static void test_message_in_pieces_of_any_size(void)
{
    static uint8_t message[FRAME_HEADER_SIZE + FRAME_MAX_PAYLOAD];
    frame_write_header(message, FRAME_MAX_PAYLOAD);
    memset(message + FRAME_HEADER_SIZE, 'x', FRAME_MAX_PAYLOAD);
    const size_t steps[] = {1, 2, 3, 20, 509, 512, 10000};
    for (size_t i = 0; i < sizeof(steps) / sizeof(steps[0]); i++) {
        frame_reader_reset(&reader);
        CHECK(feed(message, sizeof(message), steps[i]) == FRAME_COMPLETE);
        CHECK(reader.length == FRAME_MAX_PAYLOAD);
        CHECK(strlen(reader.payload) == FRAME_MAX_PAYLOAD);
    }
}

static void test_header_is_big_endian(void)
{
    uint8_t header[2];
    frame_write_header(header, 0x0102);
    CHECK(header[0] == 1 && header[1] == 2);
}

static void test_bad_lengths(void)
{
    frame_reader_reset(&reader);
    CHECK(feed((const uint8_t[]){0, 0}, 2, 1) == FRAME_INVALID);
    frame_reader_reset(&reader);
    CHECK(feed((const uint8_t[]){0x10, 0x01}, 2, 2) == FRAME_INVALID);
}

static void test_exchanged_medium_is_noticed(void)
{
    medium_t medium = {0};
    medium_replace(&medium, true);
    CHECK(!medium_readable(&medium));
    CHECK(medium_test_ready(&medium) == MEDIUM_ABSENT);
    CHECK(medium_test_ready(&medium) == MEDIUM_CHANGED);
    CHECK(medium_test_ready(&medium) == MEDIUM_READY);
    CHECK(medium_readable(&medium));
    medium_replace(&medium, false);
    CHECK(medium_test_ready(&medium) == MEDIUM_ABSENT);
    CHECK(medium_test_ready(&medium) == MEDIUM_ABSENT);
    CHECK(!medium_readable(&medium));
}

static void test_utf8(void)
{
    const char *text = "aä€😀";
    const uint32_t expected[] = {'a', 0xe4, 0x20ac, 0x1f600};
    for (int i = 0; i < 4; i++) {
        uint32_t character;
        CHECK(utf8_next(&text, &character));
        CHECK(character == expected[i]);
    }
    CHECK(*text == '\0');
    const char *invalid[] = {"\xc3", "\xc0\x80", "\xff", "\xed\xa0\x80", "\x80", "\xf4\x90\x80\x80"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        uint32_t character;
        text = invalid[i];
        CHECK(!utf8_next(&text, &character));
    }
}

int main(void)
{
    RUN(test_message_in_pieces_of_any_size);
    RUN(test_header_is_big_endian);
    RUN(test_bad_lengths);
    RUN(test_exchanged_medium_is_noticed);
    RUN(test_utf8);
}
