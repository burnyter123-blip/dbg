#pragma once

#include <stdbool.h>

/*
 * What the PC is told about the drive's medium. An operating system only
 * notices an exchanged medium if it first sees none and then a changed one.
 */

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
/* The PC knows nothing of this drive any more, so there is nothing to report. A
 * BIOS gives up on a drive that first says it is empty. */
void medium_reconnected(medium_t *medium);
/* Answer to a TEST UNIT READY from the PC. */
medium_answer_t medium_test_ready(medium_t *medium);
/* Whether blocks may be read right now. */
bool medium_readable(const medium_t *medium);
