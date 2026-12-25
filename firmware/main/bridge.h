#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    BRIDGE_CONTROL,
    BRIDGE_DATA,
} bridge_channel_t;

typedef enum {
    BRIDGE_ACCEPTED,
    BRIDGE_ACCEPTED_ANSWER_LATER,
    BRIDGE_NO_ROOM,
} bridge_write_result_t;

void bridge_init(void);
void bridge_start(void);

bridge_write_result_t bridge_app_write(bridge_channel_t channel, const uint8_t *data, size_t length);
void bridge_app_subscribed(bridge_channel_t channel, bool subscribed);
void bridge_app_disconnected(void);

void bridge_set_dtr(bool dtr, bool endpoint_busy);
size_t bridge_agent_room(void);
void bridge_agent_write(const uint8_t *data, size_t length);
size_t bridge_agent_read(uint8_t *data, size_t length, bool transmitter_idle, uint32_t *generation);

bool bridge_agent_connected(void);
bool bridge_app_attached(void);

bool bridge_request_alive(void);
void bridge_queue_event(const char *json);
void bridge_network_changed(void);
