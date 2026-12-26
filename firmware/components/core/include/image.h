#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define IMAGE_STEM_MAX 32
#define IMAGE_NAME_SIZE (IMAGE_STEM_MAX + sizeof(".iso"))
#define IMAGE_PARTS_MAX 64
#define IMAGE_SECTOR_SIZE 512
#define IMAGE_DISC_BLOCK_SIZE 2048

typedef enum {
    IMAGE_AS_AUTO,
    IMAGE_AS_DISK,
    IMAGE_AS_DISC,
} image_as_t;

bool image_as_parse(const char *text, image_as_t *as);
bool image_file_name(const char *name, char file[IMAGE_NAME_SIZE]);
bool image_is_disc_file(const char *file);
bool image_part_number(const char *entry, char file[IMAGE_NAME_SIZE], unsigned *number);
bool image_starts_as_disk(const uint8_t first[IMAGE_SECTOR_SIZE]);
const char *image_choose(const char *file, bool starts_as_disk, uint64_t size, image_as_t as, bool *as_disc);
