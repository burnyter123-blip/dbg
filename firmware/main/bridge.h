#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Connects the USB side, the BLE side and the control task. It holds the one
 * lock around the link and the uplink, and all buffers between them.
 */

typedef enum {
    BRIDGE_CONTROL,
    BRIDGE_DATA,
} bridge_channel_t;

typedef enum {
    BRIDGE_ACCEPTED,
    /* Control only: accepted, but the write must only be answered once the bridge calls
     * ble_answer_write(). */
    BRIDGE_ACCEPTED_ANSWER_LATER,
    BRIDGE_NO_ROOM,
} bridge_write_result_t;

void bridge_init(void);
void bridge_start(void);

/* Called by the BLE side, only for an authenticated app. */
bridge_write_result_t bridge_app_write(bridge_channel_t channel, const uint8_t *data, size_t length);
void bridge_app_subscribed(bridge_channel_t channel, bool subscribed);
void bridge_app_disconnected(void);

/* Called by the USB task. */
void bridge_set_dtr(bool dtr, bool endpoint_busy);
size_t bridge_agent_room(void);
void bridge_agent_write(const uint8_t *data, size_t length);
/* `generation` changes when bytes given out earlier have become void. */
size_t bridge_agent_read(uint8_t *data, size_t length, bool transmitter_idle, uint32_t *generation);

bool bridge_agent_connected(void);
bool bridge_app_attached(void);

/* For the control task: the app that sent the current request is still there. */
bool bridge_request_alive(void);
/* Sends an event after the reply to the current request. */
void bridge_queue_event(const char *json);
