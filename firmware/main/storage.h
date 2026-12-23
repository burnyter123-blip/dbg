#pragma once

#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

/*
 * The microSD card and the drive the PC sees. Everything is read-only: the PC
 * and the firmware read the same card at the same time.
 *
 * Images: "agent" is the whole card, "none" an empty drive, and any other name
 * the file /images/NAME.img on the card. Such a file is there to start the PC
 * from: showing one is the boot mode. It outlasts a loss of power, because many
 * PCs cut it when they restart, and ends when the PC ejects the drive.
 */

#define STORAGE_ROOT "/sd"
#define STORAGE_VOLUME_LABEL "RDBG"
#define STORAGE_BLOCK_SIZE 512

void storage_init(void);
bool storage_present(void);
bool storage_label_wrong(void);
const char *storage_image(void);
bool storage_boot_mode(void);
/* NULL, or why the image cannot be shown to the PC. */
const char *storage_set_image(const char *name);
/* The PC ejected the drive. */
void storage_eject(void);
/* The PC has lost the device and will find it again as a new one. */
void storage_reconnected(void);

typedef enum {
    STORAGE_READY,
    STORAGE_ABSENT,
    STORAGE_CHANGED,
} storage_answer_t;

storage_answer_t storage_test_ready(void);
/* Zero while there is no medium. */
uint32_t storage_block_count(void);
bool storage_read(uint32_t block, uint32_t offset, void *buffer, uint32_t length);
