#include "check.h"
#include "uplink.h"

static link_t link_state;
static uplink_t uplink;
static uplink_chunk_t chunk;

#define TEXT(value) #value
#define LIMIT(bytes) "{\"event\":\"data_limit\",\"bytes\":" TEXT(bytes) "}"
#define FIRST_LIMIT LIMIT(16384)

static void expect_message(size_t max_length, const char *json)
{
    char received[256];
    size_t length = 0;
    size_t total = FRAME_HEADER_SIZE + strlen(json);
    while (length < total) {
        CHECK(uplink_next(&uplink, &link_state, max_length, &chunk));
        CHECK(chunk.channel == UPLINK_CONTROL);
        CHECK(chunk.length <= max_length);
        memcpy(received + length, chunk.data, chunk.length);
        length += chunk.length;
    }
    CHECK(length == total);
    CHECK((size_t)((uint8_t)received[0] << 8 | (uint8_t)received[1]) == strlen(json));
    received[length] = '\0';
    CHECK_TEXT(received + FRAME_HEADER_SIZE, json);
}

static void start(void)
{
    link_init(&link_state);
    uplink_init(&uplink);
    uplink_set_control(&uplink, true);
    link_set_app(&link_state, true);
    expect_message(100, FIRST_LIMIT);
}

static void test_events_come_before_the_data_of_their_session(void)
{
    start();
    link_set_dtr(&link_state, true, false, 0);
    link_agent_write(&link_state, (const uint8_t *)"old", 3);
    link_set_dtr(&link_state, false, false, 1);
    link_set_dtr(&link_state, true, false, 1000);
    link_agent_write(&link_state, (const uint8_t *)"new", 3);
    expect_message(20, "{\"event\":\"agent_connected\"}");
    expect_message(20, "{\"event\":\"agent_disconnected\"}");
    expect_message(20, "{\"event\":\"agent_connected\"}");
    CHECK(uplink_next(&uplink, &link_state, 512, &chunk));
    CHECK(chunk.channel == UPLINK_DATA && chunk.length == 3 && memcmp(chunk.data, "new", 3) == 0);
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
}

static void test_a_message_is_not_interrupted(void)
{
    start();
    const char *reply = "{\"id\":1,\"result\":{\"a\":\"0123456789\"}}";
    uplink_submit(&uplink, reply, strlen(reply));
    CHECK(!uplink_can_submit(&uplink));
    CHECK(uplink_next(&uplink, &link_state, 20, &chunk));
    link_set_dtr(&link_state, true, false, 0);
    link_agent_write(&link_state, (const uint8_t *)"data", 4);
    CHECK(uplink_next(&uplink, &link_state, 20, &chunk));
    CHECK(memcmp(chunk.data, reply + 18, strlen(reply) - 18) == 0);
    CHECK(uplink_can_submit(&uplink));
    expect_message(100, "{\"event\":\"agent_connected\"}");
    CHECK(uplink_next(&uplink, &link_state, 512, &chunk));
    CHECK(chunk.channel == UPLINK_DATA);
}

static void test_stale_chunks_are_recognised(void)
{
    start();
    link_set_dtr(&link_state, true, false, 0);
    expect_message(100, "{\"event\":\"agent_connected\"}");
    link_agent_write(&link_state, (const uint8_t *)"data", 4);
    CHECK(uplink_next(&uplink, &link_state, 512, &chunk));
    CHECK(uplink_is_current(&uplink, &link_state, &chunk));
    link_set_dtr(&link_state, false, false, 1);
    CHECK(!uplink_is_current(&uplink, &link_state, &chunk));

    CHECK(uplink_next(&uplink, &link_state, 512, &chunk));
    CHECK(chunk.channel == UPLINK_CONTROL);
    CHECK(uplink_is_current(&uplink, &link_state, &chunk));
    uplink_disconnected(&uplink);
    CHECK(!uplink_is_current(&uplink, &link_state, &chunk));
}

static void test_nothing_is_kept_for_an_app_that_does_not_listen(void)
{
    start();
    uplink_set_control(&uplink, false);
    link_set_dtr(&link_state, true, false, 0);
    uplink_submit(&uplink, "{}", 2);
    CHECK(uplink_can_submit(&uplink));
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
    uplink_set_control(&uplink, true);
    expect_message(100, FIRST_LIMIT);
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
}

static void test_the_app_learns_how_much_it_may_write(void)
{
    start();
    link_set_dtr(&link_state, true, false, 0);
    link_state.resetting = false;
    expect_message(100, "{\"event\":\"agent_connected\"}");
    uint8_t block[LINK_MAX_WRITE] = {0};
    while (link_app_write(&link_state, block, sizeof(block))) {
    }
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
    for (int i = 0; i < 7; i++) {
        CHECK(link_agent_read(&link_state, block, sizeof(block), false, 0) == sizeof(block));
        CHECK(!uplink_limit_due(&uplink, &link_state));
    }
    CHECK(link_agent_read(&link_state, block, sizeof(block), false, 0) == sizeof(block));
    CHECK(uplink_limit_due(&uplink, &link_state));
    expect_message(20, LIMIT(20480));
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
    /* What the closed port swallows is free again. */
    link_set_dtr(&link_state, false, false, 1);
    expect_message(100, "{\"event\":\"agent_disconnected\"}");
    expect_message(100, LIMIT(32768));

    uplink_disconnected(&uplink);
    link_app_disconnected(&link_state);
    uplink_set_control(&uplink, true);
    CHECK(!uplink_next(&uplink, &link_state, 512, &chunk));
    link_set_app(&link_state, true);
    expect_message(100, FIRST_LIMIT);
}

int main(void)
{
    RUN(test_events_come_before_the_data_of_their_session);
    RUN(test_a_message_is_not_interrupted);
    RUN(test_stale_chunks_are_recognised);
    RUN(test_the_app_learns_how_much_it_may_write);
    RUN(test_nothing_is_kept_for_an_app_that_does_not_listen);
}
