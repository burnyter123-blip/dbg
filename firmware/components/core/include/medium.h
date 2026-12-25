#pragma once

#include <stdbool.h>

/* An operating system only notices an exchanged medium if it first sees none and then a changed one. */
typedef struct {
    bool present;
    bool removal_unreported;
    bool change_unreported;
} medium_t;

typedef enum {
    MEDIUM_READY,
    MEDIUM_ABSENT,
    MEDIUM_CHANGED,
} medium_answer_t;

void medium_replace(medium_t *medium, bool present);
/* After a reconnect nothing is reported: a BIOS gives up on a drive that first says it is empty. */
void medium_reconnected(medium_t *medium);
medium_answer_t medium_test_ready(medium_t *medium);
bool medium_readable(const medium_t *medium);
