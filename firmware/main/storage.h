#pragma once

#include "board.h"
#include "control.h"
#include "medium.h"
#include <stdbool.h>
#include <stdint.h>

#define STORAGE_ROOT "/sd"
#define STORAGE_VOLUME_LABEL "RDBG"
#define STORAGE_BLOCK_SIZE 512

void storage_init(const board_sd_t *sd, bool keeps_image);
bool storage_present(void);
bool storage_agents_missing(void);
const char *storage_image(void);
bool storage_boot_mode(void);
const char *storage_set_image(const char *name, image_as_t as);
const char *storage_list_images(uint32_t from, control_image_t *found, int capacity, int *count, bool *more);
bool storage_is_disc(void);
uint32_t storage_block_size(void);
void storage_eject(void);
bool storage_hold(void);
void storage_release(void);
void storage_unmount(void);
bool storage_mount(void);
uint64_t storage_card_bytes(void);
void storage_reconnected(void);
void storage_host_configured(void);

medium_answer_t storage_test_ready(void);
uint32_t storage_block_count(void);
bool storage_read(uint32_t block, uint32_t offset, void *buffer, uint32_t length);
