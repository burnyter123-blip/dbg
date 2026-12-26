#include "storage.h"

#include "card.h"
#include "esp_attr.h"
#include "esp_log.h"
#include "esp_vfs_fat.h"
#include "ff.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "image.h"
#include "nvs.h"
#include "sdmmc_cmd.h"
#include "tusb.h"
#include "vdrive.h"
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

#define NO_FILE (-1)
#define IMAGE_FOLDER "0:/images"
#define IMAGE_PATH_SIZE (sizeof(IMAGE_FOLDER "/.99") + IMAGE_NAME_SIZE)
#define CLUSTER_MAP_SIZE 64
#define NVS_NAMESPACE "storage"
#define NVS_BOOT_IMAGE "boot_image"
#define AGENT_FOLDER STORAGE_ROOT "/drive"
#define TOOLS_FOLDER STORAGE_ROOT "/tools"

static const char *TAG = "storage";

typedef enum {
    SHOWN_NONE,
    SHOWN_AGENT,
    SHOWN_TOOLS,
    SHOWN_BOOT,
} shown_t;

static sdmmc_card_t *card;
static const board_sd_t *slot;
static bool held;

static struct {
    uint32_t block, blocks;
    bool ready;
    WORD_ALIGNED_ATTR uint8_t data[CFG_TUD_MSC_EP_BUFSIZE];
} ahead;
static uint32_t next_block;
static TaskHandle_t ahead_task;
static void read_ahead(void *argument);

static StaticSemaphore_t lock_storage;
static SemaphoreHandle_t lock;
static medium_t medium;
static shown_t shown = SHOWN_NONE;
static char image_name[IMAGE_NAME_SIZE] = "none";
static struct {
    char file[IMAGE_NAME_SIZE];
    FIL *part;
    bool is_open;
    unsigned open_part;
    unsigned parts;
    uint32_t part_bytes;
    DWORD cluster_map[CLUSTER_MAP_SIZE];
} image;
static bool is_disc;
static uint32_t block_size = STORAGE_BLOCK_SIZE;
static uint32_t block_count;
static unsigned times_configured;
static bool agents_missing;

static vdrive_t drive;
static const char *drive_folder;
static int drive_file = NO_FILE;
static int drive_file_index;

static void remember_boot_image(const char *name)
{
    char kept[IMAGE_NAME_SIZE + 2];
    if (name != NULL) {
        snprintf(kept, sizeof(kept), "%c:%s", is_disc ? 'c' : 'd', name);
    }
    nvs_handle_t nvs;
    ESP_ERROR_CHECK(nvs_open(NVS_NAMESPACE, NVS_READWRITE, &nvs));
    esp_err_t error = name != NULL ? nvs_set_str(nvs, NVS_BOOT_IMAGE, kept) : nvs_erase_key(nvs, NVS_BOOT_IMAGE);
    if (error == ESP_OK) {
        error = nvs_commit(nvs);
    }
    if (error != ESP_OK && error != ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGE(TAG, "the boot mode was not saved: %s", esp_err_to_name(error));
    }
    nvs_close(nvs);
}

static bool recall_boot_image(char name[IMAGE_NAME_SIZE], image_as_t *as)
{
    nvs_handle_t nvs;
    if (nvs_open(NVS_NAMESPACE, NVS_READONLY, &nvs) != ESP_OK) {
        return false;
    }
    char kept[IMAGE_NAME_SIZE + 2];
    size_t size = sizeof(kept);
    bool found = nvs_get_str(nvs, NVS_BOOT_IMAGE, kept, &size) == ESP_OK;
    nvs_close(nvs);
    if (!found) {
        return false;
    }
    bool has_kind = kept[0] != '\0' && kept[1] == ':';
    *as = !has_kind ? IMAGE_AS_AUTO : kept[0] == 'c' ? IMAGE_AS_DISC : IMAGE_AS_DISK;
    strlcpy(name, has_kind ? kept + 2 : kept, IMAGE_NAME_SIZE);
    return true;
}

static void close_files(void)
{
    if (image.is_open) {
        f_close(image.part);
        image.is_open = false;
    }
    free(image.part);
    image.part = NULL;
    if (drive_file != NO_FILE) {
        close(drive_file);
        drive_file = NO_FILE;
    }
}

static bool read_drive_file(void *context, int index, uint32_t offset, void *buffer, size_t length)
{
    if (drive_file == NO_FILE || drive_file_index != index) {
        if (drive_file != NO_FILE) {
            close(drive_file);
        }
        char path[sizeof(STORAGE_ROOT "/drive/") + VDRIVE_NAME_SIZE];
        snprintf(path, sizeof(path), "%s/%s", drive_folder, drive.files[index].name);
        drive_file = open(path, O_RDONLY);
        drive_file_index = index;
    }
    return drive_file != NO_FILE && lseek(drive_file, (off_t)offset, SEEK_SET) >= 0 &&
           read(drive_file, buffer, length) == (ssize_t)length;
}

static int list_folder(const char *folder)
{
    vdrive_begin(&drive, read_drive_file, NULL);
    drive_folder = folder;
    DIR *directory = opendir(folder);
    if (directory == NULL) {
        return 0;
    }
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        char path[sizeof(STORAGE_ROOT "/drive/") + VDRIVE_NAME_SIZE];
        struct stat status;
        if (entry->d_type != DT_REG || snprintf(path, sizeof(path), "%s/%s", folder, entry->d_name) >= (int)sizeof(path) ||
            stat(path, &status) != 0) {
            continue;
        }
        if (!vdrive_add(&drive, entry->d_name, (uint32_t)status.st_size)) {
            ESP_LOGW(TAG, "%s is not shown to the PC", path);
        }
    }
    closedir(directory);
    vdrive_finish(&drive);
    return drive.count;
}

static void show(shown_t what, const char *name, uint32_t blocks)
{
    shown = what;
    if (what != SHOWN_BOOT) {
        is_disc = false;
        block_size = STORAGE_BLOCK_SIZE;
    }
    block_count = blocks;
    times_configured = 0;
    ahead.ready = false;
    ahead.blocks = 0;
    memset(image_name, 0, sizeof(image_name));
    strcpy(image_name, name);
    medium_replace(&medium, blocks > 0);
}

static bool show_folder(shown_t what, const char *name, const char *folder)
{
    close_files();
    if (card == NULL || list_folder(folder) == 0) {
        show(SHOWN_NONE, "none", 0);
        return false;
    }
    show(what, name, drive.sectors);
    return true;
}

static void show_agents(void)
{
    agents_missing = !show_folder(SHOWN_AGENT, "agent", AGENT_FOLDER);
}

static void part_path(char path[IMAGE_PATH_SIZE], const char *file, unsigned part)
{
    if (part == 0) {
        snprintf(path, IMAGE_PATH_SIZE, IMAGE_FOLDER "/%s", file);
    } else {
        snprintf(path, IMAGE_PATH_SIZE, IMAGE_FOLDER "/%s.%u", file, part);
    }
}

static bool measure(const char *file, unsigned *parts, uint32_t *part_bytes, uint64_t *bytes)
{
    char path[IMAGE_PATH_SIZE];
    FILINFO found;
    uint32_t last = 0;
    *bytes = 0;
    for (*parts = 0; *parts < IMAGE_PARTS_MAX; (*parts)++) {
        part_path(path, file, *parts);
        if (f_stat(path, &found) != FR_OK || (found.fattrib & AM_DIR) != 0) {
            break;
        }
        if (*parts == 0) {
            *part_bytes = (uint32_t)found.fsize;
        } else if (last != *part_bytes) {
            return false;
        }
        last = (uint32_t)found.fsize;
        *bytes += found.fsize;
    }
    return *parts > 0 && *part_bytes > 0 && last <= *part_bytes;
}

static bool read_first_sector(const char *file, uint8_t sector[IMAGE_SECTOR_SIZE])
{
    char path[IMAGE_PATH_SIZE];
    part_path(path, file, 0);
    FIL *probe = malloc(sizeof(*probe));
    if (probe == NULL || f_open(probe, path, FA_READ) != FR_OK) {
        free(probe);
        return false;
    }
    UINT count = 0;
    FRESULT result = f_read(probe, sector, IMAGE_SECTOR_SIZE, &count);
    f_close(probe);
    free(probe);
    return result == FR_OK && count == IMAGE_SECTOR_SIZE;
}

static bool open_part(unsigned part)
{
    if (image.is_open && image.open_part == part) {
        return true;
    }
    if (image.is_open) {
        f_close(image.part);
        image.is_open = false;
    }
    char path[IMAGE_PATH_SIZE];
    part_path(path, image.file, part);
    if (image.part == NULL || f_open(image.part, path, FA_READ) != FR_OK) {
        return false;
    }
    image.cluster_map[0] = CLUSTER_MAP_SIZE;
    image.part->cltbl = image.cluster_map;
    if (f_lseek(image.part, CREATE_LINKMAP) != FR_OK) {
        image.part->cltbl = NULL;
    }
    image.is_open = true;
    image.open_part = part;
    return true;
}

static bool read_image(uint64_t offset, uint8_t *buffer, size_t length)
{
    while (length > 0) {
        unsigned part = (unsigned)(offset / image.part_bytes);
        uint32_t within = (uint32_t)(offset % image.part_bytes);
        size_t chunk = MIN(length, image.part_bytes - within);
        UINT count = 0;
        if (part >= image.parts || !open_part(part) || f_lseek(image.part, within) != FR_OK ||
            f_read(image.part, buffer, chunk, &count) != FR_OK || count != chunk) {
            return false;
        }
        offset += chunk;
        buffer += chunk;
        length -= chunk;
    }
    return true;
}

static const char *show_boot_image(const char *name, image_as_t as)
{
    char file[IMAGE_NAME_SIZE];
    if (strlen(name) >= IMAGE_NAME_SIZE || !image_file_name(name, file)) {
        return "image names have up to 32 letters, digits, - and _, and may end in .img or .iso";
    }
    unsigned parts;
    uint32_t part_bytes;
    uint64_t bytes;
    static uint8_t sector[IMAGE_SECTOR_SIZE];
    if (!measure(file, &parts, &part_bytes, &bytes) || !read_first_sector(file, sector)) {
        return "there is no such image on the SD card, or its pieces do not fit together";
    }
    bool as_disc;
    const char *problem = image_choose(file, image_starts_as_disk(sector), bytes, as, &as_disc);
    if (problem != NULL) {
        return problem;
    }
    close_files();
    image.part = malloc(sizeof(*image.part));
    if (image.part == NULL) {
        show(SHOWN_NONE, "none", 0);
        return "the dongle has too little memory left for an image";
    }
    strcpy(image.file, file);
    image.parts = parts;
    image.part_bytes = part_bytes;
    is_disc = as_disc;
    block_size = as_disc ? IMAGE_DISC_BLOCK_SIZE : STORAGE_BLOCK_SIZE;
    show(SHOWN_BOOT, name, (uint32_t)(bytes / block_size));
    return NULL;
}

const char *storage_list_images(uint32_t from, control_image_t *found, int capacity, int *count, bool *more)
{
    *count = 0;
    *more = false;
    xSemaphoreTake(lock, portMAX_DELAY);
    FF_DIR folder;
    if (card == NULL || held || f_opendir(&folder, IMAGE_FOLDER) != FR_OK) {
        xSemaphoreGive(lock);
        return card == NULL ? "there is no SD card" : held ? "the SD card is open over USB" : NULL;
    }
    static FILINFO entry;
    static uint8_t sector[IMAGE_SECTOR_SIZE];
    uint32_t index = 0;
    while (f_readdir(&folder, &entry) == FR_OK && entry.fname[0] != '\0') {
        char file[IMAGE_NAME_SIZE];
        if ((entry.fattrib & AM_DIR) != 0 || strlen(entry.fname) >= IMAGE_NAME_SIZE ||
            !image_file_name(entry.fname, file) || strcmp(file, entry.fname) != 0 || index++ < from) {
            continue;
        }
        if (*count == capacity) {
            *more = true;
            break;
        }
        unsigned parts;
        uint32_t part_bytes;
        control_image_t *listed = &found[*count];
        strcpy(listed->name, file);
        if (!measure(file, &parts, &part_bytes, &listed->size)) {
            listed->size = 0;
        }
        listed->starts_as_disk = read_first_sector(file, sector) && image_starts_as_disk(sector);
        (*count)++;
    }
    f_closedir(&folder);
    xSemaphoreGive(lock);
    return NULL;
}

bool storage_is_disc(void)
{
    return is_disc;
}

uint32_t storage_block_size(void)
{
    return block_size;
}

void storage_init(const board_sd_t *sd, bool keeps_image)
{
    lock = xSemaphoreCreateMutexStatic(&lock_storage);
    static StaticTask_t tcb;
    static StackType_t stack[3072];
    ahead_task = xTaskCreateStaticPinnedToCore(read_ahead, "card", sizeof(stack), NULL, 6, stack, &tcb, 0);
    slot = sd;
    if (sd->type == SD_NONE) {
        return;
    }
    esp_err_t error = card_mount(sd, STORAGE_ROOT, &card);
    if (error != ESP_OK) {
        ESP_LOGW(TAG, "no usable SD card: %s", esp_err_to_name(error));
        card = NULL;
        return;
    }
    show_agents();
    char boot_image[IMAGE_NAME_SIZE];
    image_as_t as;
    if (!keeps_image) {
        remember_boot_image(NULL);
    } else if (recall_boot_image(boot_image, &as)) {
        const char *problem = show_boot_image(boot_image, as);
        if (problem != NULL) {
            ESP_LOGW(TAG, "%s: %s", boot_image, problem);
        }
    }
    medium_reconnected(&medium);
}

bool storage_hold(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    bool free_to_hold = shown != SHOWN_BOOT;
    if (free_to_hold) {
        close_files();
        show(SHOWN_NONE, "none", 0);
        held = true;
    }
    xSemaphoreGive(lock);
    return free_to_hold;
}

void storage_release(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    held = false;
    show_agents();
    xSemaphoreGive(lock);
}

void storage_unmount(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    close_files();
    if (card != NULL) {
        esp_vfs_fat_sdcard_unmount(STORAGE_ROOT, card);
        card = NULL;
    }
    xSemaphoreGive(lock);
}

bool storage_mount(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    if (card == NULL && slot != NULL && slot->type != SD_NONE && card_mount(slot, STORAGE_ROOT, &card) != ESP_OK) {
        card = NULL;
    }
    bool mounted = card != NULL;
    if (mounted && !held && shown == SHOWN_NONE) {
        show_agents();
    }
    xSemaphoreGive(lock);
    return mounted;
}

uint64_t storage_card_bytes(void)
{
    return card != NULL ? (uint64_t)card->csd.capacity * STORAGE_BLOCK_SIZE : 0;
}

bool storage_present(void)
{
    return card != NULL;
}

bool storage_agents_missing(void)
{
    return agents_missing;
}

const char *storage_image(void)
{
    return image_name;
}

bool storage_boot_mode(void)
{
    return shown == SHOWN_BOOT;
}

const char *storage_set_image(const char *name, image_as_t as)
{
    const char *problem = NULL;
    xSemaphoreTake(lock, portMAX_DELAY);
    if (strcmp(name, image_name) == 0 && (shown != SHOWN_BOOT || as == IMAGE_AS_AUTO)) {
    } else if (held) {
        problem = "the SD card is open over USB";
    } else if (strcmp(name, "none") == 0) {
        close_files();
        show(SHOWN_NONE, "none", 0);
        remember_boot_image(NULL);
    } else if (card == NULL) {
        problem = "there is no SD card";
    } else if (strcmp(name, "agent") == 0) {
        show_agents();
        remember_boot_image(NULL);
        problem = agents_missing ? "the SD card has no agents; fill it on the website" : NULL;
    } else {
        problem = show_boot_image(name, as);
        if (problem == NULL) {
            remember_boot_image(name);
        }
    }
    xSemaphoreGive(lock);
    return problem;
}

static void show_next(void)
{
    switch (shown) {
    case SHOWN_BOOT:
        if (!show_folder(SHOWN_TOOLS, "tools", TOOLS_FOLDER)) {
            show_agents();
        }
        break;
    case SHOWN_TOOLS:
        show_agents();
        break;
    case SHOWN_AGENT:
    case SHOWN_NONE:
        close_files();
        show(SHOWN_NONE, "none", 0);
        break;
    }
    remember_boot_image(NULL);
}

void storage_eject(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    show_next();
    xSemaphoreGive(lock);
}

void storage_host_configured(void)
{
    if (lock == NULL) {
        return;
    }
    xSemaphoreTake(lock, portMAX_DELAY);
    times_configured++;
    if (shown == SHOWN_TOOLS && times_configured > 1) {
        show_next();
        medium_reconnected(&medium);
    }
    xSemaphoreGive(lock);
}

void storage_reconnected(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    medium_reconnected(&medium);
    xSemaphoreGive(lock);
}

medium_answer_t storage_test_ready(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    medium_answer_t answer = medium_test_ready(&medium);
    xSemaphoreGive(lock);
    return answer;
}

uint32_t storage_block_count(void)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    uint32_t count = medium_readable(&medium) ? block_count : 0;
    xSemaphoreGive(lock);
    return count;
}

static bool read_blocks(uint32_t block, void *buffer, uint32_t blocks)
{
    if (!medium_readable(&medium) || block >= block_count || blocks > block_count - block) {
        return false;
    }
    if (shown != SHOWN_BOOT) {
        return vdrive_read(&drive, block, buffer, blocks);
    }
    return read_image((uint64_t)block * block_size, buffer, blocks * block_size);
}

static void read_ahead(void *argument)
{
    while (true) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        xSemaphoreTake(lock, portMAX_DELAY);
        ahead.ready = ahead.blocks > 0 && read_blocks(ahead.block, ahead.data, ahead.blocks);
        xSemaphoreGive(lock);
    }
}

bool storage_read(uint32_t block, uint32_t offset, void *buffer, uint32_t length)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    if (offset % block_size != 0 || length % block_size != 0) {
        xSemaphoreGive(lock);
        return false;
    }
    block += offset / block_size;
    uint32_t blocks = length / block_size;
    bool success = true;
    if (ahead.ready && ahead.block == block && ahead.blocks >= blocks && medium_readable(&medium)) {
        memcpy(buffer, ahead.data, length);
    } else {
        success = read_blocks(block, buffer, blocks);
    }
    bool in_order = block == next_block;
    next_block = block + blocks;
    ahead.ready = false;
    ahead.block = next_block;
    ahead.blocks = success && in_order && next_block < block_count ? MIN(CFG_TUD_MSC_EP_BUFSIZE / block_size, block_count - next_block) : 0;
    bool more = ahead.blocks > 0;
    xSemaphoreGive(lock);
    if (more) {
        xTaskNotifyGive(ahead_task);
    }
    return success;
}
