#pragma once

#include "board.h"
#include "sdmmc_cmd.h"

/* The slot of the board, which must have one. */

/* Mounts the card's file system. It must never be written to through this. */
esp_err_t card_mount(const board_sd_t *sd, const char *root, sdmmc_card_t **card);
/* Only starts the card, whatever is on it. */
esp_err_t card_open(const board_sd_t *sd, sdmmc_card_t *card);
void card_close(sdmmc_card_t *card);
