#include "uplink.h"

#include <assert.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>

/* Often enough that the app never waits while the agent keeps reading. */
#define LIMIT_STEP (LINK_BUFFER_SIZE / 4)

static void drop_messages(uplink_t *uplink)
{
    uplink->message_length = 0;
    uplink->current = NULL;
    uplink->announced_limit = 0;
}

void uplink_init(uplink_t *uplink)
{
    memset(uplink, 0, sizeof(*uplink));
}

void uplink_disconnected(uplink_t *uplink)
{
    uplink->connection++;
    uplink->control_subscribed = false;
    drop_messages(uplink);
}

void uplink_set_control(uplink_t *uplink, bool subscribed)
{
    uplink->control_subscribed = subscribed;
    drop_messages(uplink);
}

bool uplink_can_submit(const uplink_t *uplink)
{
    return uplink->message_length == 0;
}

static size_t write_message(uint8_t *buffer, const char *json, size_t length)
{
    frame_write_header(buffer, length);
    memcpy(buffer + FRAME_HEADER_SIZE, json, length);
    return FRAME_HEADER_SIZE + length;
}

void uplink_submit(uplink_t *uplink, const char *json, size_t length)
{
    assert(uplink_can_submit(uplink));
    if (uplink->control_subscribed) {
        uplink->message_length = write_message(uplink->message, json, length);
    }
}

static void start_message(uplink_t *uplink, const uint8_t *message, size_t length)
{
    uplink->current = message;
    uplink->current_length = length;
    uplink->current_offset = 0;
}

static void start_event(uplink_t *uplink, const char *json)
{
    start_message(uplink, uplink->event, write_message(uplink->event, json, strlen(json)));
}

bool uplink_limit_due(const uplink_t *uplink, const link_t *link)
{
    /* Not before the app subscribed to the data as well: BlueZ loses what comes
     * before it has finished subscribing to the first characteristic. */
    return uplink->control_subscribed && link->app_subscribed &&
           link_app_limit(link) - uplink->announced_limit >= LIMIT_STEP;
}

static void announce_limit(uplink_t *uplink, const link_t *link)
{
    char json[64];
    uplink->announced_limit = link_app_limit(link);
    snprintf(json, sizeof(json), "{\"event\":\"data_limit\",\"bytes\":%" PRIu64 "}", uplink->announced_limit);
    start_event(uplink, json);
}

static void next_control_piece(uplink_t *uplink, size_t max_length, uplink_chunk_t *chunk)
{
    size_t length = uplink->current_length - uplink->current_offset;
    if (length > max_length) {
        length = max_length;
    }
    memcpy(chunk->data, uplink->current + uplink->current_offset, length);
    chunk->channel = UPLINK_CONTROL;
    chunk->length = length;
    uplink->current_offset += length;
    if (uplink->current_offset == uplink->current_length) {
        if (uplink->current == uplink->message) {
            uplink->message_length = 0;
        }
        uplink->current = NULL;
    }
}

bool uplink_next(uplink_t *uplink, link_t *link, size_t max_length, uplink_chunk_t *chunk)
{
    assert(max_length > 0 && max_length <= sizeof(chunk->data));
    chunk->connection = uplink->connection;
    chunk->generation = link->generation;

    link_event_t event;
    while (uplink->current == NULL && link_next_event(link, &event)) {
        if (uplink->control_subscribed) {
            start_event(uplink, event == LINK_AGENT_CONNECTED ? "{\"event\":\"agent_connected\"}"
                                                             : "{\"event\":\"agent_disconnected\"}");
        }
    }
    if (uplink->current == NULL && uplink_limit_due(uplink, link)) {
        announce_limit(uplink, link);
    }
    if (uplink->current == NULL && uplink->message_length > 0) {
        start_message(uplink, uplink->message, uplink->message_length);
    }
    if (uplink->current != NULL) {
        next_control_piece(uplink, max_length, chunk);
        return true;
    }
    chunk->channel = UPLINK_DATA;
    chunk->length = link_app_read(link, chunk->data, max_length);
    return chunk->length > 0;
}

bool uplink_is_current(const uplink_t *uplink, const link_t *link, const uplink_chunk_t *chunk)
{
    return chunk->connection == uplink->connection &&
           (chunk->channel == UPLINK_CONTROL ? uplink->control_subscribed : chunk->generation == link->generation);
}
