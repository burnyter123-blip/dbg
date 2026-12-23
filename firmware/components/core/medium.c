#include "medium.h"

void medium_replace(medium_t *medium, bool present)
{
    medium->present = present;
    medium->removal_unreported = true;
    medium->change_unreported = true;
}

medium_answer_t medium_test_ready(medium_t *medium)
{
    if (medium->removal_unreported || !medium->present) {
        medium->removal_unreported = false;
        return MEDIUM_ABSENT;
    }
    if (medium->change_unreported) {
        medium->change_unreported = false;
        return MEDIUM_CHANGED;
    }
    return MEDIUM_READY;
}

void medium_reconnected(medium_t *medium)
{
    medium->removal_unreported = false;
    medium->change_unreported = false;
}

bool medium_readable(const medium_t *medium)
{
    return medium->present && !medium->removal_unreported && !medium->change_unreported;
}
