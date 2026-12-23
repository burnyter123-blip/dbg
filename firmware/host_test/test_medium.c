#include "check.h"
#include "medium.h"

static void test_exchange_is_reported(void)
{
    medium_t medium = {.present = true};
    CHECK(medium_test_ready(&medium) == MEDIUM_READY);
    medium_replace(&medium, true);
    CHECK(!medium_readable(&medium));
    CHECK(medium_test_ready(&medium) == MEDIUM_ABSENT);
    CHECK(medium_test_ready(&medium) == MEDIUM_CHANGED);
    CHECK(medium_test_ready(&medium) == MEDIUM_READY);
    CHECK(medium_readable(&medium));
}

static void test_ready_at_once_after_reconnecting(void)
{
    medium_t medium = {.present = true};
    medium_replace(&medium, true);
    medium_reconnected(&medium);
    CHECK(medium_readable(&medium));
    CHECK(medium_test_ready(&medium) == MEDIUM_READY);
    medium_replace(&medium, false);
    medium_reconnected(&medium);
    CHECK(medium_test_ready(&medium) == MEDIUM_ABSENT);
}

int main(void)
{
    RUN(test_exchange_is_reported);
    RUN(test_ready_at_once_after_reconnecting);
    return 0;
}
