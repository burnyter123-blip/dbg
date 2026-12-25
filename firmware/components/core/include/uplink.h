#pragma once

#include "frame.h"
#include "link.h"

typedef struct {
    bool control_subscribed;
    uint32_t connection;
    uint64_t announced_limit;

    uint8_t event[FRAME_HEADER_SIZE + 64];
    uint8_t message[FRAME_HEADER_SIZE + FRAME_MAX_PAYLOAD];
    size_t message_length;

    const uint8_t *current;
    size_t current_length;
    size_t current_offset;
} uplink_t;

typedef struct {
    enum { UPLINK_CONTROL, UPLINK_DATA } channel;
    uint32_t connection;
    uint32_t generation;
    size_t length;
    uint8_t data[LINK_MAX_WRITE];
} uplink_chunk_t;

void uplink_init(uplink_t *uplink);
void uplink_disconnected(uplink_t *uplink);
void uplink_set_control(uplink_t *uplink, bool subscribed);

bool uplink_can_submit(const uplink_t *uplink);
void uplink_submit(uplink_t *uplink, const char *json, size_t length);

bool uplink_limit_due(const uplink_t *uplink, const link_t *link);
bool uplink_next(uplink_t *uplink, link_t *link, size_t max_length, uplink_chunk_t *chunk);
bool uplink_is_current(const uplink_t *uplink, const link_t *link, const uplink_chunk_t *chunk);
