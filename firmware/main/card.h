#pragma once

#include "board.h"
#include "sdmmc_cmd.h"

/* The PC reads the card at the same time: never write to it through this mount. */
esp_err_t card_mount(const board_sd_t *sd, const char *root, sdmmc_card_t **card);
esp_err_t card_open(const board_sd_t *sd, sdmmc_card_t *card);
void card_close(sdmmc_card_t *card);
