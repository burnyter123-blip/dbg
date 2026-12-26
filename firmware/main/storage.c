#include "storage.h"

#include "card.h"
#include "esp_attr.h"
#include "esp_log.h"
#include "esp_vfs_fat.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"
#include "sdmmc_cmd.h"
#include "tusb.h"
#include "vdrive.h"
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

#define IMAGE_NAME_SIZE 33
#define NO_FILE (-1)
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

#define AHEAD_BLOCKS (CFG_TUD_MSC_EP_BUFSIZE / STORAGE_BLOCK_SIZE)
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
static int image_file = NO_FILE;
static uint32_t block_count;
static unsigned times_configured;
static bool agents_missing;

static vdrive_t drive;
static const char *drive_folder;
static int drive_file = NO_FILE;
static int drive_file_index;

static void remember_boot_image(const char *name)
{
    nvs_handle_t nvs;
    ESP_ERROR_CHECK(nvs_open(NVS_NAMESPACE, NVS_READWRITE, &nvs));
    esp_err_t error = name != NULL ? nvs_set_str(nvs, NVS_BOOT_IMAGE, name) : nvs_erase_key(nvs, NVS_BOOT_IMAGE);
    if (error == ESP_OK) {
        error = nvs_commit(nvs);
    }
    if (error != ESP_OK && error != ESP_ERR_NVS_NOT_FOUND) {
        ESP_LOGE(TAG, "the boot mode was not saved: %s", esp_err_to_name(error));
    }
    nvs_close(nvs);
}

static bool recall_boot_image(char name[IMAGE_NAME_SIZE])
{
    nvs_handle_t nvs;
    if (nvs_open(NVS_NAMESPACE, NVS_READONLY, &nvs) != ESP_OK) {
        return false;
    }
    size_t size = IMAGE_NAME_SIZE;
    bool found = nvs_get_str(nvs, NVS_BOOT_IMAGE, name, &size) == ESP_OK;
    nvs_close(nvs);
    return found;
}

static void close_files(void)
{
    if (image_file != NO_FILE) {
        close(image_file);
        image_file = NO_FILE;
    }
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

static void show(shown_t what, const char *name, int file, uint32_t blocks)
{
    shown = what;
    image_file = file;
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
        show(SHOWN_NONE, "none", NO_FILE, 0);
        return false;
    }
    show(what, name, NO_FILE, drive.sectors);
    return true;
}

static void show_agents(void)
{
    agents_missing = !show_folder(SHOWN_AGENT, "agent", AGENT_FOLDER);
}

static bool valid_name(const char *name)
{
    size_t length = strlen(name);
    if (length == 0 || length >= IMAGE_NAME_SIZE || strcmp(name, "tools") == 0) {
        return false;
    }
    for (; *name != '\0'; name++) {
        if (!isalnum((unsigned char)*name) && *name != '-' && *name != '_') {
            return false;
        }
    }
    return true;
}

static const char *show_boot_image(const char *name)
{
    if (!valid_name(name)) {
        return "image names have up to 32 letters, digits, - and _";
    }
    char path[sizeof(STORAGE_ROOT "/images/.img") + IMAGE_NAME_SIZE];
    snprintf(path, sizeof(path), STORAGE_ROOT "/images/%s.img", name);
    int file = open(path, O_RDONLY);
    if (file < 0) {
        return "there is no such image on the SD card";
    }
    struct stat status;
    if (fstat(file, &status) != 0 || status.st_size < STORAGE_BLOCK_SIZE || status.st_size % STORAGE_BLOCK_SIZE != 0) {
        close(file);
        return "the image is empty or not a multiple of 512 bytes";
    }
    close_files();
    show(SHOWN_BOOT, name, file, (uint32_t)status.st_size / STORAGE_BLOCK_SIZE);
    return NULL;
}

void storage_init(const board_sd_t *sd)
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
    if (recall_boot_image(boot_image)) {
        const char *problem = show_boot_image(boot_image);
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
        show(SHOWN_NONE, "none", NO_FILE, 0);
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

const char *storage_set_image(const char *name)
{
    const char *problem = NULL;
    xSemaphoreTake(lock, portMAX_DELAY);
    if (strcmp(name, image_name) == 0) {
    } else if (strcmp(name, "none") == 0) {
        close_files();
        show(SHOWN_NONE, "none", NO_FILE, 0);
        remember_boot_image(NULL);
    } else if (card == NULL) {
        problem = "there is no SD card";
    } else if (strcmp(name, "agent") == 0) {
        show_agents();
        remember_boot_image(NULL);
        problem = agents_missing ? "the SD card has no agents; fill it on the website" : NULL;
    } else {
        problem = show_boot_image(name);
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
        show(SHOWN_NONE, "none", NO_FILE, 0);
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
    size_t length = blocks * STORAGE_BLOCK_SIZE;
    return lseek(image_file, (off_t)block * STORAGE_BLOCK_SIZE, SEEK_SET) >= 0 &&
           read(image_file, buffer, length) == (ssize_t)length;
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
    if (offset % STORAGE_BLOCK_SIZE != 0 || length % STORAGE_BLOCK_SIZE != 0) {
        return false;
    }
    block += offset / STORAGE_BLOCK_SIZE;
    uint32_t blocks = length / STORAGE_BLOCK_SIZE;
    xSemaphoreTake(lock, portMAX_DELAY);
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
    ahead.blocks = success && in_order && next_block < block_count ? MIN(AHEAD_BLOCKS, block_count - next_block) : 0;
    bool more = ahead.blocks > 0;
    xSemaphoreGive(lock);
    if (more) {
        xTaskNotifyGive(ahead_task);
    }
    return success;
}
