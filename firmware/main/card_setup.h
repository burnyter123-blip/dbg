#pragma once

#include "board.h"

/* Lets the web flasher fill the SD card over USB, instead of the normal
 * operation, until it is finished and the board restarts. Returns at once;
 * `board` must stay valid. */
void card_setup_start(const board_t *board);
