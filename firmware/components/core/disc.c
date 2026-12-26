#include "disc.h"

#include <stdbool.h>
#include <string.h>

#define READ_TOC 0x43
#define READ_HEADER 0x44
#define GET_CONFIGURATION 0x46
#define GET_EVENT_STATUS 0x4a
#define READ_DISC_INFORMATION 0x51
#define MODE_SENSE_10 0x5a
#define SET_SPEED 0xbb

#define LEAD_OUT 0xaa
#define DATA_TRACK 0x14
#define FRAMES_BEFORE_DATA 150
#define LARGEST_CD_BLOCKS 405000
#define PROFILE_CD 0x0008
#define PROFILE_DVD 0x0010
#define PAGE_CAPABILITIES 0x2a
#define PAGE_ALL 0x3f

static void put16(uint8_t *at, uint32_t value)
{
    at[0] = (uint8_t)(value >> 8);
    at[1] = (uint8_t)value;
}

static void put32(uint8_t *at, uint32_t value)
{
    put16(at, value >> 16);
    put16(at + 2, value);
}

static void put_minutes(uint8_t *at, uint32_t block)
{
    uint32_t frame = block + FRAMES_BEFORE_DATA;
    at[0] = (uint8_t)(frame / (75 * 60));
    at[1] = (uint8_t)(frame / 75 % 60);
    at[2] = (uint8_t)(frame % 75);
}

static void put_address(uint8_t *at, uint32_t block, bool in_minutes)
{
    if (in_minutes) {
        at[0] = 0;
        put_minutes(at + 1, block);
    } else {
        put32(at, block);
    }
}

static int tracks(const uint8_t *command, uint32_t blocks, uint8_t *answer, bool in_minutes)
{
    if (command[6] > 1 && command[6] != LEAD_OUT) {
        return DISC_BAD_FIELD;
    }
    put16(answer, 18);
    answer[2] = answer[3] = 1;
    answer[5] = DATA_TRACK;
    answer[6] = 1;
    put_address(answer + 8, 0, in_minutes);
    answer[13] = DATA_TRACK;
    answer[14] = LEAD_OUT;
    put_address(answer + 16, blocks, in_minutes);
    return 20;
}

static int sessions(uint8_t *answer, bool in_minutes)
{
    put16(answer, 10);
    answer[2] = answer[3] = 1;
    answer[5] = DATA_TRACK;
    answer[6] = 1;
    put_address(answer + 8, 0, in_minutes);
    return 12;
}

static int whole_contents(uint32_t blocks, uint8_t *answer)
{
    static const uint8_t POINTS[] = {0xa0, 0xa1, 0xa2, 0x01};
    put16(answer, 2 + 11 * sizeof(POINTS));
    answer[2] = answer[3] = 1;
    for (size_t i = 0; i < sizeof(POINTS); i++) {
        uint8_t *entry = answer + 4 + 11 * i;
        entry[0] = 1;
        entry[1] = DATA_TRACK;
        entry[3] = POINTS[i];
        if (POINTS[i] == 0xa2) {
            put_minutes(entry + 8, blocks);
        } else if (POINTS[i] == 0x01) {
            put_minutes(entry + 8, 0);
        } else {
            entry[8] = 1;
        }
    }
    return 4 + 11 * (int)sizeof(POINTS);
}

static int contents(const uint8_t *command, uint32_t blocks, uint8_t *answer)
{
    bool in_minutes = (command[1] & 0x02) != 0;
    uint8_t format = command[2] & 0x0f;
    if (format == 0) {
        format = command[9] >> 6;
    }
    switch (format) {
    case 0: return tracks(command, blocks, answer, in_minutes);
    case 1: return sessions(answer, in_minutes);
    case 2: return whole_contents(blocks, answer);
    default: return DISC_BAD_FIELD;
    }
}

static int header(const uint8_t *command, uint8_t *answer)
{
    uint32_t block = (uint32_t)command[2] << 24 | (uint32_t)command[3] << 16 | (uint32_t)command[4] << 8 | command[5];
    answer[0] = 1;
    put_address(answer + 4, block, (command[1] & 0x02) != 0);
    return 8;
}

static uint16_t profile(uint32_t blocks)
{
    return blocks > LARGEST_CD_BLOCKS ? PROFILE_DVD : PROFILE_CD;
}

static int configuration(const uint8_t *command, uint32_t blocks, uint8_t *answer)
{
    static const uint8_t FEATURES[] = {
        0x00, 0x00, 0x03, 0x08, 0x00, 0x10, 0x00, 0x00, 0x00, 0x08, 0x00, 0x00,
        0x00, 0x01, 0x0b, 0x08, 0x00, 0x00, 0x00, 0x08, 0x01, 0x00, 0x00, 0x00,
        0x00, 0x03, 0x03, 0x04, 0x29, 0x00, 0x00, 0x00,
        0x00, 0x10, 0x01, 0x08, 0x00, 0x00, 0x08, 0x00, 0x00, 0x01, 0x00, 0x00,
    };
    int length = 8;
    put16(answer + 6, profile(blocks));
    if (command[2] == 0 && command[3] == 0) {
        memcpy(answer + 8, FEATURES, sizeof(FEATURES));
        answer[8 + (profile(blocks) == PROFILE_DVD ? 6 : 10)] = 1;
        length += sizeof(FEATURES);
    }
    put32(answer, (uint32_t)length - 4);
    return length;
}

static int event(const uint8_t *command, uint8_t *answer)
{
    static const uint8_t MEDIA = 0x10;
    if ((command[1] & 0x01) == 0) {
        return DISC_BAD_FIELD;
    }
    answer[3] = MEDIA;
    if ((command[4] & MEDIA) == 0) {
        answer[2] = 0x80;
        return 4;
    }
    put16(answer, 4);
    answer[2] = 0x04;
    answer[5] = 0x02;
    return 8;
}

static int information(uint8_t *answer)
{
    put16(answer, 32);
    answer[2] = 0x0e;
    answer[3] = answer[4] = answer[5] = answer[6] = 1;
    answer[7] = 0x20;
    return 34;
}

static int modes(const uint8_t *command, uint8_t *answer)
{
    static const uint8_t CAPABILITIES[] = {PAGE_CAPABILITIES, 0x12, 0x3f, 0x00, 0x60, 0x00, 0x29, 0x00, 0x0b, 0x06,
                                           0x00, 0x00, 0x02, 0x00, 0x0b, 0x06, 0x00, 0x00, 0x00, 0x00};
    uint8_t page = command[2] & 0x3f;
    int length = 8;
    if (page == PAGE_CAPABILITIES || page == PAGE_ALL) {
        memcpy(answer + 8, CAPABILITIES, sizeof(CAPABILITIES));
        length += sizeof(CAPABILITIES);
    }
    put16(answer, (uint32_t)length - 2);
    return length;
}

int disc_command(const uint8_t command[16], uint32_t blocks, uint8_t *answer, size_t capacity)
{
    uint8_t whole[64] = {0};
    int length;
    switch (command[0]) {
    case READ_TOC: length = contents(command, blocks, whole); break;
    case READ_HEADER: length = header(command, whole); break;
    case GET_CONFIGURATION: length = configuration(command, blocks, whole); break;
    case GET_EVENT_STATUS: length = event(command, whole); break;
    case READ_DISC_INFORMATION: length = information(whole); break;
    case MODE_SENSE_10: length = modes(command, whole); break;
    case SET_SPEED: return 0;
    default: return DISC_NOT_SUPPORTED;
    }
    if (length < 0) {
        return length;
    }
    size_t asked = (size_t)command[7] << 8 | command[8];
    size_t given = (size_t)length;
    given = given < asked ? given : asked;
    given = given < capacity ? given : capacity;
    memcpy(answer, whole, given);
    return (int)given;
}
