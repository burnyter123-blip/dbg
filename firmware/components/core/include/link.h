#pragma once

#include "ring.h"

/*
 * The data plane between the agent (USB CDC) and the app (BLE), including the
 * link reset of ARCHITECTURE.md 6.1. It never looks at the bytes it carries.
 *
 * Not thread safe: the caller holds one lock around every call.
 */

#define LINK_BUFFER_SIZE 16384
/* The largest value one BLE write can carry (ATT limit). */
#define LINK_MAX_WRITE 512
/* Two length bytes plus the largest frame they can announce. */
#define LINK_RESET_ZEROS 65537

typedef enum {
    LINK_AGENT_CONNECTED,
    LINK_AGENT_DISCONNECTED,
} link_event_t;

#define LINK_MAX_EVENTS 8

typedef struct {
    bool dtr;
    bool app_subscribed;

    /* From a reset until the agent drops DTR. Nothing is forwarded. */
    bool resetting;
    uint32_t zeros_left;
    uint32_t burst_left;
    bool burst_settling;
    uint32_t next_burst_at;

    /* A packet of the previous session was still in the USB endpoint when DTR
     * dropped. It cannot be taken back; the next session may read it first. */
    bool leftover_packet;
    uint32_t dtr_dropped_at;

    ring_t to_app;
    ring_t to_agent;
    uint8_t to_app_storage[LINK_BUFFER_SIZE];
    uint8_t to_agent_storage[LINK_BUFFER_SIZE];
    /* Changes whenever the buffers are emptied, so that a chunk already taken
     * out can be recognised as stale. */
    uint32_t generation;
    /* Bytes the app has written since it connected, discarded ones included. */
    uint64_t app_written;

    link_event_t events[LINK_MAX_EVENTS];
    size_t event_count;
} link_t;

void link_init(link_t *link);

/* endpoint_busy: a packet to the agent is waiting in the USB endpoint. */
void link_set_dtr(link_t *link, bool dtr, bool endpoint_busy, uint32_t now_ms);
void link_poll(link_t *link, bool endpoint_busy, uint32_t now_ms);

/* The app subscribed to "data out" (true) or unsubscribed (false). */
void link_set_app(link_t *link, bool subscribed);
void link_app_disconnected(link_t *link);

/* Agent -> app. link_agent_room() is SIZE_MAX while bytes are discarded. */
size_t link_agent_room(const link_t *link);
void link_agent_write(link_t *link, const uint8_t *data, size_t length);
size_t link_app_read(link_t *link, uint8_t *data, size_t length);

/* App -> agent. False if there is no room, which only an app that writes past
 * link_app_limit() can cause. */
bool link_app_write(link_t *link, const uint8_t *data, size_t length);
/* How many bytes the app may have written in total since it connected. Never
 * goes down during a connection. */
uint64_t link_app_limit(const link_t *link);
/* Bytes for the agent: data, or the zeros of a reset.
 * transmitter_idle: everything given out before has been read by the PC. */
size_t link_agent_read(link_t *link, uint8_t *data, size_t length, bool transmitter_idle, uint32_t now_ms);

bool link_next_event(link_t *link, link_event_t *event);
