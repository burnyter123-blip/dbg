#include "vdrive.h"

#include <ctype.h>
#include <string.h>

#define RESERVED_SECTORS 1
#define TABLES 2
#define ROOT_ENTRIES 512
#define ENTRY_SIZE 32
#define ROOT_SECTORS (ROOT_ENTRIES * ENTRY_SIZE / VDRIVE_SECTOR_SIZE)
#define ENTRIES_PER_SECTOR (VDRIVE_SECTOR_SIZE / ENTRY_SIZE)
#define TABLE_ENTRIES_PER_SECTOR (VDRIVE_SECTOR_SIZE / 2)
#define FIRST_CLUSTER 2
#define FEWEST_CLUSTERS 8192
#define MOST_CLUSTERS 65000
#define SMALLEST_CLUSTER 4
#define LARGEST_CLUSTER 64
#define LAST_CLUSTER 0xffff
#define LONG_NAME_CHARACTERS 13
#define ATTRIBUTE_READ_ONLY 0x01
#define ATTRIBUTE_LABEL 0x08
#define ATTRIBUTE_ARCHIVE 0x20
#define ATTRIBUTE_LONG_NAME 0x0f
#define LAST_LONG_ENTRY 0x40
#define FILE_DATE (((2026 - 1980) << 9) | (1 << 5) | 1)

static void put16(uint8_t *at, uint32_t value)
{
    at[0] = (uint8_t)value;
    at[1] = (uint8_t)(value >> 8);
}

static void put32(uint8_t *at, uint32_t value)
{
    put16(at, value);
    put16(at + 2, value >> 16);
}

static bool name_allowed(const char *name)
{
    size_t length = strlen(name);
    if (length == 0 || length >= VDRIVE_NAME_SIZE || name[0] == '.' || name[length - 1] == '.') {
        return false;
    }
    for (; *name != '\0'; name++) {
        if (!isalnum((unsigned char)*name) && strchr("-_.", *name) == NULL) {
            return false;
        }
    }
    return true;
}

static uint32_t clusters_for(uint32_t size, uint32_t cluster_sectors)
{
    uint32_t bytes = cluster_sectors * VDRIVE_SECTOR_SIZE;
    return size / bytes + (size % bytes != 0);
}

static uint32_t clusters_needed(const vdrive_t *drive, uint32_t cluster_sectors)
{
    uint32_t total = 0;
    for (int i = 0; i < drive->count; i++) {
        total += clusters_for(drive->files[i].size, cluster_sectors);
    }
    return total;
}

void vdrive_begin(vdrive_t *drive, vdrive_read_file_t read_file, void *context)
{
    memset(drive, 0, sizeof(*drive));
    drive->read_file = read_file;
    drive->context = context;
}

bool vdrive_add(vdrive_t *drive, const char *name, uint32_t size)
{
    if (drive->count == VDRIVE_MAX_FILES || !name_allowed(name)) {
        return false;
    }
    vdrive_file_t *file = &drive->files[drive->count];
    strcpy(file->name, name);
    file->size = size;
    drive->count++;
    if (clusters_needed(drive, LARGEST_CLUSTER) > MOST_CLUSTERS) {
        drive->count--;
        return false;
    }
    return true;
}

void vdrive_finish(vdrive_t *drive)
{
    drive->cluster_sectors = SMALLEST_CLUSTER;
    while (clusters_needed(drive, drive->cluster_sectors) > MOST_CLUSTERS) {
        drive->cluster_sectors *= 2;
    }
    uint32_t cluster = FIRST_CLUSTER;
    uint16_t entry = 1;
    uint32_t serial = 2166136261u;
    for (int i = 0; i < drive->count; i++) {
        vdrive_file_t *file = &drive->files[i];
        file->clusters = clusters_for(file->size, drive->cluster_sectors);
        file->first_cluster = file->clusters > 0 ? cluster : 0;
        cluster += file->clusters;
        size_t length = strlen(file->name);
        file->entries = (uint8_t)(length / LONG_NAME_CHARACTERS + (length % LONG_NAME_CHARACTERS != 0) + 1);
        file->first_entry = entry;
        entry += file->entries;
        for (const char *c = file->name; *c != '\0'; c++) {
            serial = (serial ^ (uint8_t)*c) * 16777619u;
        }
        serial = (serial ^ file->size) * 16777619u;
    }
    uint32_t used = cluster - FIRST_CLUSTER;
    drive->clusters = used > FEWEST_CLUSTERS ? used : FEWEST_CLUSTERS;
    drive->table_sectors = (drive->clusters + FIRST_CLUSTER + TABLE_ENTRIES_PER_SECTOR - 1) / TABLE_ENTRIES_PER_SECTOR;
    drive->data_start = RESERVED_SECTORS + TABLES * drive->table_sectors + ROOT_SECTORS;
    drive->sectors = drive->data_start + drive->clusters * drive->cluster_sectors;
    drive->serial = serial;
}

static void boot_sector(const vdrive_t *drive, uint8_t *sector)
{
    static const uint8_t jump[] = {0xeb, 0x3c, 0x90};
    memcpy(sector, jump, sizeof(jump));
    memcpy(sector + 3, "RDBG    ", 8);
    put16(sector + 11, VDRIVE_SECTOR_SIZE);
    sector[13] = (uint8_t)drive->cluster_sectors;
    put16(sector + 14, RESERVED_SECTORS);
    sector[16] = TABLES;
    put16(sector + 17, ROOT_ENTRIES);
    put16(sector + 19, drive->sectors < 0x10000 ? drive->sectors : 0);
    sector[21] = 0xf8;
    put16(sector + 22, drive->table_sectors);
    put16(sector + 24, 63);
    put16(sector + 26, 255);
    put32(sector + 32, drive->sectors < 0x10000 ? 0 : drive->sectors);
    sector[36] = 0x80;
    sector[38] = 0x29;
    put32(sector + 39, drive->serial);
    memcpy(sector + 43, VDRIVE_LABEL "       ", 11);
    memcpy(sector + 54, "FAT16   ", 8);
    sector[510] = 0x55;
    sector[511] = 0xaa;
}

static void table_sector(const vdrive_t *drive, uint32_t index, uint8_t *sector)
{
    uint32_t first = index * TABLE_ENTRIES_PER_SECTOR;
    uint32_t end = first + TABLE_ENTRIES_PER_SECTOR;
    for (int i = 0; i < drive->count; i++) {
        const vdrive_file_t *file = &drive->files[i];
        uint32_t last = file->first_cluster + file->clusters;
        uint32_t from = file->first_cluster > first ? file->first_cluster : first;
        for (uint32_t cluster = from; cluster < last && cluster < end; cluster++) {
            put16(sector + (cluster - first) * 2, cluster + 1 == last ? LAST_CLUSTER : cluster + 1);
        }
    }
    if (index == 0) {
        put16(sector, 0xfff8);
        put16(sector + 2, LAST_CLUSTER);
    }
}

static void short_name(const vdrive_t *drive, int index, uint8_t name[11])
{
    const char *full = drive->files[index].name;
    memcpy(name, "RDBG~   ", 8);
    name[5] = (uint8_t)('0' + index / 100);
    name[6] = (uint8_t)('0' + index / 10 % 10);
    name[7] = (uint8_t)('0' + index % 10);
    memset(name + 8, ' ', 3);
    const char *dot = strrchr(full, '.');
    for (int i = 0; dot != NULL && i < 3 && isalnum((unsigned char)dot[1 + i]); i++) {
        name[8 + i] = (uint8_t)toupper((unsigned char)dot[1 + i]);
    }
}

static uint8_t name_checksum(const uint8_t name[11])
{
    uint8_t sum = 0;
    for (int i = 0; i < 11; i++) {
        sum = (uint8_t)(((sum & 1) << 7) + (sum >> 1) + name[i]);
    }
    return sum;
}

static void long_entry(const vdrive_file_t *file, const uint8_t alias[11], int part, uint8_t *entry)
{
    static const uint8_t places[LONG_NAME_CHARACTERS] = {1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30};
    size_t length = strlen(file->name);
    int parts = file->entries - 1;
    entry[0] = (uint8_t)((part + 1) | (part + 1 == parts ? LAST_LONG_ENTRY : 0));
    entry[11] = ATTRIBUTE_LONG_NAME;
    entry[13] = name_checksum(alias);
    for (int i = 0; i < LONG_NAME_CHARACTERS; i++) {
        size_t at = (size_t)part * LONG_NAME_CHARACTERS + (size_t)i;
        put16(entry + places[i], at < length ? (uint8_t)file->name[at] : at == length ? 0 : 0xffff);
    }
}

static void root_entry(const vdrive_t *drive, uint32_t index, uint8_t *entry)
{
    if (index == 0) {
        memcpy(entry, VDRIVE_LABEL "       ", 11);
        entry[11] = ATTRIBUTE_LABEL;
        put16(entry + 24, FILE_DATE);
        return;
    }
    for (int i = 0; i < drive->count; i++) {
        const vdrive_file_t *file = &drive->files[i];
        if (index < file->first_entry || index >= (uint32_t)file->first_entry + file->entries) {
            continue;
        }
        uint8_t alias[11];
        short_name(drive, i, alias);
        int parts = file->entries - 1;
        int position = (int)(index - file->first_entry);
        if (position < parts) {
            long_entry(file, alias, parts - 1 - position, entry);
            return;
        }
        memcpy(entry, alias, sizeof(alias));
        entry[11] = ATTRIBUTE_READ_ONLY | ATTRIBUTE_ARCHIVE;
        put16(entry + 16, FILE_DATE);
        put16(entry + 18, FILE_DATE);
        put16(entry + 24, FILE_DATE);
        put16(entry + 26, file->first_cluster);
        put32(entry + 28, file->size);
        return;
    }
}

static bool data_sectors(vdrive_t *drive, uint32_t sector, uint8_t *buffer, uint32_t sectors, uint32_t *done)
{
    uint32_t cluster = FIRST_CLUSTER + sector / drive->cluster_sectors;
    for (int i = 0; i < drive->count; i++) {
        const vdrive_file_t *file = &drive->files[i];
        if (cluster < file->first_cluster || cluster >= file->first_cluster + file->clusters) {
            continue;
        }
        uint32_t first = (file->first_cluster - FIRST_CLUSTER) * drive->cluster_sectors;
        uint32_t left = file->clusters * drive->cluster_sectors - (sector - first);
        *done = sectors < left ? sectors : left;
        uint32_t offset = (sector - first) * VDRIVE_SECTOR_SIZE;
        size_t length = (size_t)*done * VDRIVE_SECTOR_SIZE;
        size_t stored = offset >= file->size ? 0 : file->size - offset < length ? file->size - offset : length;
        return stored == 0 || drive->read_file(drive->context, i, offset, buffer, stored);
    }
    *done = 1;
    return true;
}

bool vdrive_read(vdrive_t *drive, uint32_t sector, void *buffer, uint32_t sectors)
{
    if (sector >= drive->sectors || sectors > drive->sectors - sector) {
        return false;
    }
    uint8_t *out = buffer;
    memset(out, 0, (size_t)sectors * VDRIVE_SECTOR_SIZE);
    while (sectors > 0) {
        uint32_t done = 1;
        if (sector == 0) {
            boot_sector(drive, out);
        } else if (sector < RESERVED_SECTORS + TABLES * drive->table_sectors) {
            table_sector(drive, (sector - RESERVED_SECTORS) % drive->table_sectors, out);
        } else if (sector < drive->data_start) {
            uint32_t first = (sector - (drive->data_start - ROOT_SECTORS)) * ENTRIES_PER_SECTOR;
            for (uint32_t i = 0; i < ENTRIES_PER_SECTOR; i++) {
                root_entry(drive, first + i, out + i * ENTRY_SIZE);
            }
        } else if (!data_sectors(drive, sector - drive->data_start, out, sectors, &done)) {
            return false;
        }
        sector += done;
        sectors -= done;
        out += (size_t)done * VDRIVE_SECTOR_SIZE;
    }
    return true;
}
