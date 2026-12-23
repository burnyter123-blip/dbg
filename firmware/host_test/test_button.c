#include "button.h"
#include "check.h"

/* Close to the end of the clock, which wraps after 49 days. */
#define START (UINT32_MAX - 3000)

static void test_short_press(void)
{
    button_t button = {0};
    CHECK(button_update(&button, false, START) == BUTTON_NOTHING);
    CHECK(button_update(&button, true, START + 50) == BUTTON_PRESSED);
    CHECK(button_update(&button, true, START + 100) == BUTTON_NOTHING);
    CHECK(button_countdown(&button, START + 100) == 0);
    CHECK(button_update(&button, false, START + 150) == BUTTON_NOTHING);
}

static void test_hold(void)
{
    button_t button = {0};
    int held = 0;
    for (uint32_t time = 0; time <= 30000; time += 50) {
        button_event_t event = button_update(&button, true, START + time);
        CHECK((event == BUTTON_PRESSED) == (time == 0));
        CHECK((event == BUTTON_HELD) == (time == BUTTON_HOLD_MS));
        held += event == BUTTON_HELD;
    }
    CHECK(held == 1);
}

static void test_countdown(void)
{
    button_t button = {0};
    button_update(&button, true, START);
    CHECK(button_countdown(&button, START + 1999) == 0);
    CHECK(button_countdown(&button, START + 2000) == 8);
    CHECK(button_countdown(&button, START + 9999) == 1);
    button_update(&button, true, START + 10000);
    CHECK(button_countdown(&button, START + 10000) == 0);
}

static void test_letting_go_cancels(void)
{
    button_t button = {0};
    button_update(&button, true, START);
    CHECK(button_update(&button, false, START + 9900) == BUTTON_NOTHING);
    CHECK(button_countdown(&button, START + 9900) == 0);
    CHECK(button_update(&button, true, START + 9950) == BUTTON_PRESSED);
    CHECK(button_update(&button, true, START + 10050) == BUTTON_NOTHING);
}

int main(void)
{
    RUN(test_short_press);
    RUN(test_hold);
    RUN(test_countdown);
    RUN(test_letting_go_cancels);
}
