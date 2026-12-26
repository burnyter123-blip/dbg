#pragma once

#include "board.h"
#include "screen.h"

void card_setup_start(const board_t *board);
void card_setup_allow(void);
bool card_setup_button(void);
bool card_setup_open(void);
bool card_setup_showing(setup_status_t *status, bool *locked);
