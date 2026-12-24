#pragma once

#include "frame.h"
#include "link.h"

/*
 * Decides what the device notifies next: control messages and agent data share
 * one BLE connection. Guarantees:
 *  - a control message is never interrupted by another one;
 *  - agent_connected / agent_disconnected reach the app before any byte of the
 *    session they announce;
 *  - the app learns how much it may write before it can run out of it for good.
 *
 * Not thread safe: use it under the same lock as the link.
 */

typedef struct {
    bool control_subscribed;
    /* A new one for every BLE connection. */
    uint32_t connection;
    /* The last link_app_limit() the app was told, 0 for none. */
    uint64_t announced_limit;

    uint8_t event[FRAME_HEADER_SIZE + 64];
    uint8_t message[FRAME_HEADER_SIZE + FRAME_MAX_PAYLOAD];
    size_t message_length;

    /* The message being sent: one of the two buffers above. */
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
/* The connection is gone; drops everything not sent yet. */
void uplink_disconnected(uplink_t *uplink);
void uplink_set_control(uplink_t *uplink, bool subscribed);

/* One message can wait at a time. */
bool uplink_can_submit(const uplink_t *uplink);
void uplink_submit(uplink_t *uplink, const char *json, size_t length);

/* The app may write enough more than it knows to be worth an event. */
bool uplink_limit_due(const uplink_t *uplink, const link_t *link);
bool uplink_next(uplink_t *uplink, link_t *link, size_t max_length, uplink_chunk_t *chunk);
/* False if the chunk's connection or agent session ended since it was taken. */
bool uplink_is_current(const uplink_t *uplink, const link_t *link, const uplink_chunk_t *chunk);
