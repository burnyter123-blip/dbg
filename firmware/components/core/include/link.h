#pragma once

#include "ring.h"

#define LINK_BUFFER_SIZE 16384
#define LINK_MAX_WRITE 512
/* Two length bytes plus the largest frame they can announce. */
#define LINK_RESET_ZEROS 65537

/* Not thread safe: the caller holds one lock around every call to the link and the uplink. */

typedef enum {
    LINK_AGENT_CONNECTED,
    LINK_AGENT_DISCONNECTED,
} link_event_t;

#define LINK_MAX_EVENTS 8

typedef struct {
    bool dtr;
    bool app_subscribed;

    bool resetting;
    uint32_t zeros_left;
    uint32_t burst_left;
    bool burst_settling;
    uint32_t next_burst_at;

    bool leftover_packet;
    uint32_t dtr_dropped_at;

    ring_t to_app;
    ring_t to_agent;
    uint8_t to_app_storage[LINK_BUFFER_SIZE];
    uint8_t to_agent_storage[LINK_BUFFER_SIZE];
    uint32_t generation;
    uint64_t app_written;

    link_event_t events[LINK_MAX_EVENTS];
    size_t event_count;
} link_t;

void link_init(link_t *link);

void link_set_dtr(link_t *link, bool dtr, bool endpoint_busy, uint32_t now_ms);
void link_poll(link_t *link, bool endpoint_busy, uint32_t now_ms);

void link_set_app(link_t *link, bool subscribed);
void link_app_disconnected(link_t *link);

size_t link_agent_room(const link_t *link);
void link_agent_write(link_t *link, const uint8_t *data, size_t length);
size_t link_app_read(link_t *link, uint8_t *data, size_t length);

bool link_app_write(link_t *link, const uint8_t *data, size_t length);
uint64_t link_app_limit(const link_t *link);
size_t link_agent_read(link_t *link, uint8_t *data, size_t length, bool transmitter_idle, uint32_t now_ms);

bool link_next_event(link_t *link, link_event_t *event);
