#include "check.h"
#include "link.h"

/*
 * A model of the PC side: the agent as in rdbg (u16 length, then a frame; a
 * zero-filled or empty frame ends the session), the port with DTR, and one
 * USB endpoint that holds a packet until the PC reads it.
 */

static link_t link_state;
static uint32_t now_ms;

static struct {
    bool open;
    bool failed;
    uint32_t failed_at;
    uint32_t close_delay_ms;
    uint32_t reopen_at;
    int header_bytes;
    uint32_t frame_length;
    uint32_t frame_bytes;
    uint32_t bytes_read;
    uint32_t sessions;
    uint32_t last_session_bytes;
} agent;

static struct {
    uint8_t packet[64];
    size_t length;
} endpoint;

static void agent_read(uint8_t byte)
{
    agent.bytes_read++;
    if (agent.failed) {
        return;
    }
    if (agent.header_bytes < 2) {
        agent.frame_length = agent.frame_length << 8 | byte;
        agent.header_bytes++;
        agent.frame_bytes = 0;
    } else {
        agent.frame_bytes++;
    }
    if (agent.header_bytes == 2 && agent.frame_bytes == agent.frame_length) {
        agent.failed = true;
        agent.failed_at = now_ms;
        agent.last_session_bytes = agent.bytes_read;
    }
}

static void agent_open(void)
{
    /* Linux starts reading before it raises DTR. */
    uint8_t stale[64];
    size_t stale_length = endpoint.length;
    memcpy(stale, endpoint.packet, stale_length);
    endpoint.length = 0;
    agent.open = true;
    agent.failed = false;
    agent.header_bytes = 0;
    agent.frame_length = 0;
    agent.bytes_read = 0;
    agent.sessions++;
    link_set_dtr(&link_state, true, endpoint.length > 0, now_ms);
    for (size_t i = 0; i < stale_length; i++) {
        agent_read(stale[i]);
    }
}

static void tick(void)
{
    now_ms++;
    if (agent.open && agent.failed && now_ms - agent.failed_at >= agent.close_delay_ms) {
        agent.open = false;
        agent.reopen_at = now_ms + 1000;
        link_set_dtr(&link_state, false, endpoint.length > 0, now_ms);
    }
    if (!agent.open && (int32_t)(now_ms - agent.reopen_at) >= 0) {
        agent_open();
    }
    link_poll(&link_state, endpoint.length > 0, now_ms);
    /* About as many packets as Full Speed moves in a millisecond. */
    for (int i = 0; i < 16; i++) {
        if (endpoint.length == 0) {
            endpoint.length =
                link_agent_read(&link_state, endpoint.packet, sizeof(endpoint.packet), true, now_ms);
        }
        bool half_way = i == 8 && agent.failed && now_ms - agent.failed_at + 1 == agent.close_delay_ms;
        if (!agent.open || endpoint.length == 0 || half_way) {
            break;
        }
        for (size_t j = 0; j < endpoint.length; j++) {
            agent_read(endpoint.packet[j]);
        }
        endpoint.length = 0;
    }
}

static void start(uint32_t close_delay_ms)
{
    memset(&agent, 0, sizeof(agent));
    memset(&endpoint, 0, sizeof(endpoint));
    now_ms = UINT32_MAX - 700; /* the clock wraps during the tests */
    link_init(&link_state);
    agent.close_delay_ms = close_delay_ms;
    now_ms++;
    agent_open();
}

static void drain_events(void)
{
    link_event_t event;
    while (link_next_event(&link_state, &event)) {
    }
}

static bool usable(void)
{
    return agent.open && !agent.failed && agent.bytes_read == 0 && !link_state.resetting && link_state.dtr;
}

static void reset_recovers_from(int header_bytes, uint32_t frame_length, uint32_t frame_bytes, uint32_t close_delay)
{
    start(close_delay);
    agent.header_bytes = header_bytes;
    agent.frame_length = frame_length;
    agent.frame_bytes = frame_bytes;
    link_set_app(&link_state, true);
    uint32_t sessions = agent.sessions;
    int ticks = 0;
    while (!(agent.sessions > sessions && usable())) {
        tick();
        CHECK(++ticks < 10000);
        CHECK(agent.bytes_read <= LINK_RESET_ZEROS);
        uint8_t from_old_session = 'x';
        if (link_state.resetting) {
            CHECK(link_agent_room(&link_state) == SIZE_MAX);
            link_agent_write(&link_state, &from_old_session, 1);
        }
    }
    CHECK(link_state.to_app.count == 0);
    for (int i = 0; i < 3000; i++) {
        tick();
        CHECK(usable());
    }
}

static void test_reset_in_every_frame_position(void)
{
    const uint32_t close_delays[] = {1, 2, 5, 19, 20, 21, 22, 60, 400};
    for (size_t i = 0; i < sizeof(close_delays) / sizeof(close_delays[0]); i++) {
        reset_recovers_from(0, 0, 0, close_delays[i]);
        for (uint32_t high = 0; high < 256; high += 15) {
            reset_recovers_from(1, high, 0, close_delays[i]);
        }
        for (uint32_t missing = 1; missing <= 65535; missing = missing * 3 + 1) {
            reset_recovers_from(2, 65535, 65535 - missing, close_delays[i]);
        }
        reset_recovers_from(2, 65535, 0, close_delays[i]);
        for (uint32_t missing = 60000; missing < 60000 + 2 * 1023; missing += 13) {
            reset_recovers_from(2, 65535, 65535 - missing, close_delays[i]);
        }
    }
}

static void test_idle_agent_gets_exactly_two_zeros(void)
{
    start(5);
    link_set_app(&link_state, true);
    for (int i = 0; i < 6; i++) {
        tick();
    }
    CHECK(!agent.open);
    CHECK(agent.bytes_read == 2);
    CHECK(endpoint.length == 0);
}

static void test_never_more_zeros_than_specified(void)
{
    link_init(&link_state);
    link_set_dtr(&link_state, true, false, 0);
    link_set_app(&link_state, true);
    uint32_t total = 0;
    uint8_t buffer[64];
    for (uint32_t time = 0; time < 10000; time++) {
        size_t length;
        while ((length = link_agent_read(&link_state, buffer, sizeof(buffer), true, time)) > 0) {
            for (size_t i = 0; i < length; i++) {
                CHECK(buffer[i] == 0);
            }
            total += length;
        }
    }
    CHECK(total == LINK_RESET_ZEROS);
    CHECK(link_state.resetting);
    CHECK(link_agent_room(&link_state) == SIZE_MAX);
}

static void test_burst_waits_for_the_pc(void)
{
    link_init(&link_state);
    link_set_dtr(&link_state, true, false, 0);
    link_set_app(&link_state, true);
    uint8_t buffer[64];
    CHECK(link_agent_read(&link_state, buffer, 64, true, 0) == 2);
    CHECK(link_agent_read(&link_state, buffer, 64, false, 500) == 0);
    CHECK(link_agent_read(&link_state, buffer, 64, true, 600) == 0);
    CHECK(link_agent_read(&link_state, buffer, 64, true, 1099) == 0);
    CHECK(link_agent_read(&link_state, buffer, 64, true, 1100) == 64);
    for (int i = 0; i < 15; i++) {
        link_agent_read(&link_state, buffer, 64, false, 1101);
    }
    CHECK(link_agent_read(&link_state, buffer, 64, true, 1200) == 0);
    CHECK(link_agent_read(&link_state, buffer, 64, true, 1219) == 0);
    CHECK(link_agent_read(&link_state, buffer, 64, true, 1220) == 64);
}

static void test_leftover_packet_spoils_only_its_own_session(void)
{
    start(1);
    link_set_app(&link_state, true);
    while (!(agent.sessions == 2 && usable())) {
        tick();
    }
    /* The agent closes the port while a packet of data is on its way. */
    memset(endpoint.packet, 0, sizeof(endpoint.packet));
    endpoint.length = 64;
    agent.open = false;
    agent.reopen_at = now_ms + 1000;
    link_set_dtr(&link_state, false, true, now_ms);
    drain_events();
    while (agent.sessions < 3) {
        tick();
    }
    CHECK(link_state.resetting);
    CHECK(link_agent_room(&link_state) == SIZE_MAX);
    while (agent.sessions < 4) {
        tick();
    }
    CHECK(usable());
}

static void test_packet_read_by_the_old_session_is_no_leftover(void)
{
    link_init(&link_state);
    link_set_dtr(&link_state, true, false, 0);
    link_set_dtr(&link_state, false, true, 10);
    link_set_app(&link_state, true);
    link_poll(&link_state, false, 20);
    link_set_dtr(&link_state, true, false, 1010);
    CHECK(!link_state.resetting);
}

static void test_bytes_pass_unchanged_in_both_directions(void)
{
    link_init(&link_state);
    link_set_app(&link_state, true);
    link_set_dtr(&link_state, true, false, 0);
    uint8_t in[LINK_MAX_WRITE], out[LINK_MAX_WRITE];
    uint8_t up_sent = 0, up_seen = 0, down_sent = 0, down_seen = 0;
    uint64_t written = 0;
    srand(1);
    for (int round = 0; round < 20000; round++) {
        size_t length = (size_t)rand() % (sizeof(in) + 1);
        if (length <= link_agent_room(&link_state)) {
            for (size_t i = 0; i < length; i++) {
                in[i] = up_sent++;
            }
            link_agent_write(&link_state, in, length);
        }
        length = link_app_read(&link_state, out, (size_t)rand() % (sizeof(out) + 1));
        for (size_t i = 0; i < length; i++) {
            CHECK(out[i] == up_seen++);
        }
        length = (size_t)rand() % (sizeof(in) + 1);
        if (written + length <= link_app_limit(&link_state)) {
            written += length;
            for (size_t i = 0; i < length; i++) {
                in[i] = down_sent++;
            }
            CHECK(link_app_write(&link_state, in, length));
        }
        length = link_agent_read(&link_state, out, (size_t)rand() % (sizeof(out) + 1), false, 0);
        for (size_t i = 0; i < length; i++) {
            CHECK(out[i] == down_seen++);
        }
    }
}

static void test_back_pressure(void)
{
    link_init(&link_state);
    link_set_app(&link_state, true);
    link_set_dtr(&link_state, true, false, 0);
    uint8_t block[LINK_MAX_WRITE] = {0};
    int writes = 0;
    CHECK(link_app_limit(&link_state) == LINK_BUFFER_SIZE);
    while (link_app_write(&link_state, block, sizeof(block))) {
        writes++;
    }
    CHECK(writes == LINK_BUFFER_SIZE / LINK_MAX_WRITE);
    CHECK(link_app_limit(&link_state) == LINK_BUFFER_SIZE);
    CHECK(!link_app_write(&link_state, block, 1));
    CHECK(link_agent_read(&link_state, block, 511, false, 0) == 511);
    CHECK(link_app_limit(&link_state) == LINK_BUFFER_SIZE + 511);

    while (link_agent_room(&link_state) > 0) {
        link_agent_write(&link_state, block, sizeof(block));
    }
    CHECK(link_state.to_app.count == LINK_BUFFER_SIZE);
}

static void test_bytes_are_discarded_without_app_or_agent(void)
{
    uint8_t block[LINK_MAX_WRITE] = {0};
    link_init(&link_state);
    CHECK(link_app_write(&link_state, block, sizeof(block)));
    link_set_dtr(&link_state, true, false, 0);
    CHECK(link_agent_room(&link_state) == SIZE_MAX);
    link_agent_write(&link_state, block, sizeof(block));
    CHECK(link_state.to_app.count == 0);
    CHECK(link_state.to_agent.count == 0);
    /* The app counts them as written all the same. */
    CHECK(link_app_limit(&link_state) == sizeof(block) + LINK_BUFFER_SIZE);
    link_app_disconnected(&link_state);
    CHECK(link_app_limit(&link_state) == LINK_BUFFER_SIZE);
}

static void test_buffers_are_emptied(void)
{
    uint8_t byte = 1;
    link_init(&link_state);
    link_set_app(&link_state, true);
    link_set_dtr(&link_state, true, false, 0);
    link_agent_write(&link_state, &byte, 1);
    CHECK(link_app_write(&link_state, &byte, 1));
    uint32_t generation = link_state.generation;
    link_set_dtr(&link_state, true, false, 1);
    CHECK(link_state.generation == generation);
    CHECK(link_state.to_app.count == 1);
    link_set_dtr(&link_state, false, false, 2);
    CHECK(link_state.generation != generation);
    CHECK(link_state.to_app.count == 0 && link_state.to_agent.count == 0);

    link_set_dtr(&link_state, true, false, 3);
    link_agent_write(&link_state, &byte, 1);
    link_set_app(&link_state, false);
    CHECK(link_state.to_app.count == 0);
    CHECK(link_state.resetting);
}

static void test_event_overflow_keeps_the_latest_state(void)
{
    link_init(&link_state);
    for (int i = 0; i < 9; i++) {
        link_set_dtr(&link_state, i % 2 == 0, false, (uint32_t)i);
    }
    link_event_t event = LINK_AGENT_DISCONNECTED, previous = LINK_AGENT_DISCONNECTED;
    while (link_next_event(&link_state, &event)) {
        CHECK(event != previous);
        previous = event;
    }
    CHECK(event == LINK_AGENT_CONNECTED);
}

int main(void)
{
    RUN(test_reset_in_every_frame_position);
    RUN(test_idle_agent_gets_exactly_two_zeros);
    RUN(test_never_more_zeros_than_specified);
    RUN(test_burst_waits_for_the_pc);
    RUN(test_leftover_packet_spoils_only_its_own_session);
    RUN(test_packet_read_by_the_old_session_is_no_leftover);
    RUN(test_bytes_pass_unchanged_in_both_directions);
    RUN(test_back_pressure);
    RUN(test_bytes_are_discarded_without_app_or_agent);
    RUN(test_buffers_are_emptied);
    RUN(test_event_overflow_keeps_the_latest_state);
}
