#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define VDRIVE_SECTOR_SIZE 512
#define VDRIVE_MAX_FILES 48
#define VDRIVE_NAME_SIZE 65
#define VDRIVE_LABEL "RDBG"

typedef struct {
    char name[VDRIVE_NAME_SIZE];
    uint32_t size;
    uint32_t first_cluster;
    uint32_t clusters;
    uint16_t first_entry;
    uint8_t entries;
} vdrive_file_t;

typedef bool (*vdrive_read_file_t)(void *context, int file, uint32_t offset, void *buffer, size_t length);

typedef struct {
    vdrive_file_t files[VDRIVE_MAX_FILES];
    int count;
    uint32_t cluster_sectors;
    uint32_t clusters;
    uint32_t table_sectors;
    uint32_t data_start;
    uint32_t sectors;
    uint32_t serial;
    vdrive_read_file_t read_file;
    void *context;
} vdrive_t;

void vdrive_begin(vdrive_t *drive, vdrive_read_file_t read_file, void *context);
bool vdrive_add(vdrive_t *drive, const char *name, uint32_t size);
void vdrive_finish(vdrive_t *drive);
bool vdrive_read(vdrive_t *drive, uint32_t sector, void *buffer, uint32_t sectors);
