#include "link.h"

#include <string.h>

/*
 * The zeros go out in bursts, and each burst waits until the PC has read the
 * one before. Without the pauses a packet of zeros would nearly always sit in
 * the endpoint when the agent closes the port, and spoil its next handshake.
 *
 * Two zeros end a session that waits for a frame, or one that has already read
 * a leftover packet. Such an agent gets ample time to close the port; if the
 * next burst could meet it, sessions could spoil each other forever. The other
 * bursts are for an agent in the middle of a frame; 1023 also avoids a trailing
 * empty packet.
 */
#define FIRST_BURST 2
#define FIRST_PAUSE_MS 500
#define BURST 1023
#define BURST_PAUSE_MS 20

/* The agent waits one second before it opens the port again. A packet that is
 * read sooner went to the session that just ended. */
#define LEFTOVER_AFTER_MS 200

static bool forwarding(const link_t *link)
{
    return link->dtr && link->app_subscribed && !link->resetting;
}

static bool reached(uint32_t now_ms, uint32_t deadline_ms)
{
    return (int32_t)(now_ms - deadline_ms) >= 0;
}

static void empty_buffers(link_t *link)
{
    ring_clear(&link->to_app);
    ring_clear(&link->to_agent);
    link->generation++;
}

static void start_reset(link_t *link)
{
    if (link->resetting && link->zeros_left > 0) {
        return;
    }
    link->resetting = true;
    link->zeros_left = LINK_RESET_ZEROS - FIRST_BURST;
    link->burst_left = FIRST_BURST;
    link->burst_settling = false;
}

static void push_event(link_t *link, link_event_t event)
{
    if (link->event_count == LINK_MAX_EVENTS) {
        /* The two kinds alternate, so dropping a pair keeps the order valid. */
        memmove(link->events, link->events + 2, (LINK_MAX_EVENTS - 2) * sizeof(link->events[0]));
        link->event_count -= 2;
    }
    link->events[link->event_count++] = event;
}

void link_init(link_t *link)
{
    memset(link, 0, sizeof(*link));
    ring_init(&link->to_app, link->to_app_storage, sizeof(link->to_app_storage));
    ring_init(&link->to_agent, link->to_agent_storage, sizeof(link->to_agent_storage));
}

void link_poll(link_t *link, bool endpoint_busy, uint32_t now_ms)
{
    if (!link->dtr && link->leftover_packet && !endpoint_busy &&
        !reached(now_ms, link->dtr_dropped_at + LEFTOVER_AFTER_MS)) {
        link->leftover_packet = false;
    }
}

void link_set_dtr(link_t *link, bool dtr, bool endpoint_busy, uint32_t now_ms)
{
    if (dtr == link->dtr) {
        return;
    }
    empty_buffers(link);
    if (dtr) {
        link_poll(link, endpoint_busy, now_ms);
        link->dtr = true;
        if (link->leftover_packet) {
            link->leftover_packet = false;
            start_reset(link);
        }
        push_event(link, LINK_AGENT_CONNECTED);
    } else {
        link->dtr = false;
        link->resetting = false;
        link->zeros_left = 0;
        link->burst_left = 0;
        link->leftover_packet = endpoint_busy;
        link->dtr_dropped_at = now_ms;
        push_event(link, LINK_AGENT_DISCONNECTED);
    }
}

void link_set_app(link_t *link, bool subscribed)
{
    link->app_subscribed = subscribed;
    empty_buffers(link);
    if (link->dtr) {
        start_reset(link);
    }
}

void link_app_disconnected(link_t *link)
{
    if (link->app_subscribed) {
        link_set_app(link, false);
    }
    link->app_written = 0;
}

size_t link_agent_room(const link_t *link)
{
    return forwarding(link) ? ring_free(&link->to_app) : SIZE_MAX;
}

void link_agent_write(link_t *link, const uint8_t *data, size_t length)
{
    if (forwarding(link)) {
        ring_write(&link->to_app, data, length);
    }
}

size_t link_app_read(link_t *link, uint8_t *data, size_t length)
{
    return ring_read(&link->to_app, data, length);
}

bool link_app_write(link_t *link, const uint8_t *data, size_t length)
{
    if (length > ring_free(&link->to_agent)) {
        return false;
    }
    link->app_written += length;
    if (forwarding(link)) {
        ring_write(&link->to_agent, data, length);
    }
    return true;
}

uint64_t link_app_limit(const link_t *link)
{
    return link->app_written + ring_free(&link->to_agent);
}

static size_t read_zeros(link_t *link, uint8_t *data, size_t length, bool transmitter_idle, uint32_t now_ms)
{
    if (link->burst_left == 0) {
        if (link->zeros_left == 0 || !transmitter_idle) {
            return 0;
        }
        if (link->burst_settling) {
            link->burst_settling = false;
            bool first = link->zeros_left == LINK_RESET_ZEROS - FIRST_BURST;
            link->next_burst_at = now_ms + (first ? FIRST_PAUSE_MS : BURST_PAUSE_MS);
        }
        if (!reached(now_ms, link->next_burst_at)) {
            return 0;
        }
        link->burst_left = link->zeros_left < BURST ? link->zeros_left : BURST;
        link->zeros_left -= link->burst_left;
    }
    if (length > link->burst_left) {
        length = link->burst_left;
    }
    memset(data, 0, length);
    link->burst_left -= length;
    link->burst_settling = link->burst_left == 0;
    return length;
}

size_t link_agent_read(link_t *link, uint8_t *data, size_t length, bool transmitter_idle, uint32_t now_ms)
{
    if (link->resetting) {
        return read_zeros(link, data, length, transmitter_idle, now_ms);
    }
    return ring_read(&link->to_agent, data, length);
}

bool link_next_event(link_t *link, link_event_t *event)
{
    if (link->event_count == 0) {
        return false;
    }
    *event = link->events[0];
    link->event_count--;
    memmove(link->events, link->events + 1, link->event_count * sizeof(link->events[0]));
    return true;
}
