#include "card_setup.h"

#include "card.h"
#include "clock.h"
#include "device.h"
#include "diskio_impl.h"
#include "diskio_sdmmc.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "ff.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "mbedtls/sha256.h"
#include "setup.h"
#include "setup_port.h"
#include "storage.h"
#include <assert.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define DRIVE_NUMBER 0
#define DRIVE "0:"
#define TEMPORARY DRIVE "/" SETUP_TEMPORARY
#define BUFFER_SIZE (8 * 1024)
#define SMALLEST_CARD_SECTORS (64 * 1024 * 1024 / STORAGE_BLOCK_SIZE)
#define ALIGNMENT_SECTORS (4 * 1024 * 1024 / STORAGE_BLOCK_SIZE)
#define TASK_STACK 8192
#define BEFORE_RETRY_MS 100

static const char *TAG = "card setup";

typedef struct {
    setup_t setup;
    const board_sd_t *sd;
    FIL file;
    bool file_open;
    mbedtls_sha256_context sha;
} state_t;

static state_t *state;
static const board_t *board;
static portMUX_TYPE shown = portMUX_INITIALIZER_UNLOCKED;
static _Atomic bool allowed, asked, serving, alive;
static bool holding;

static const char *describe(FRESULT result)
{
    switch (result) {
    case FR_OK: return NULL;
    case FR_DISK_ERR:
    case FR_NOT_READY: return "The SD card does not answer. Was it removed?";
    case FR_WRITE_PROTECTED: return "The SD card is write-protected";
    case FR_DENIED: return "The SD card is full or refuses the file";
    case FR_NO_PATH: return "The SD card has a file where a directory must be";
    case FR_INVALID_NAME: return "The SD card cannot have a file of that name";
    case FR_NO_FILESYSTEM: return "The SD card has no FAT32 file system";
    default: break;
    }
    ESP_LOGE(TAG, "FatFs error %d", result);
    return "The file system of the SD card is damaged";
}

static const char *on_card(const char *path)
{
    static char full[sizeof(DRIVE "/") + SETUP_PATH_MAX];
    snprintf(full, sizeof(full), DRIVE "/%s", path);
    return full;
}

static bool mounted(void)
{
    return storage_present() || storage_mount();
}

static FRESULT read_free(uint64_t *bytes)
{
    DWORD clusters;
    FATFS *fs;
    FRESULT result = f_getfree(DRIVE, &clusters, &fs);
    *bytes = result == FR_OK ? (uint64_t)clusters * fs->csize * STORAGE_BLOCK_SIZE : 0;
    return result;
}

static void get_card(setup_card_info_t *info)
{
    if (mounted()) {
        info->size = storage_card_bytes();
        info->card = read_free(&info->free) == FR_OK ? SETUP_CARD_READY : SETUP_CARD_UNREADABLE;
        return;
    }
    sdmmc_card_t *card = malloc(sizeof(*card));
    assert(card != NULL);
    if (state->sd->type != SD_NONE && card_open(state->sd, card) == ESP_OK) {
        info->size = (uint64_t)card->csd.capacity * STORAGE_BLOCK_SIZE;
        info->card = SETUP_CARD_UNREADABLE;
        card_close(card);
    }
    free(card);
}

static const char *format_raw(sdmmc_card_t *card, FATFS *fs)
{
    if (card->csd.capacity < SMALLEST_CARD_SECTORS) {
        return "The SD card is too small for FAT32. It needs at least 64 MB";
    }
    ff_diskio_register_sdmmc(DRIVE_NUMBER, card);
    const MKFS_PARM options = {.fmt = FM_FAT32, .n_fat = 2, .align = ALIGNMENT_SECTORS};
    FRESULT result = f_mkfs(DRIVE, &options, state->setup.buffer, state->setup.buffer_size);
    if (result == FR_OK) {
        result = f_mount(fs, DRIVE, 1);
    }
    if (result == FR_OK) {
        result = f_setlabel(DRIVE STORAGE_VOLUME_LABEL);
    }
    f_mount(NULL, DRIVE, 0);
    ff_diskio_unregister(DRIVE_NUMBER);
    return describe(result);
}

static const char *format(void)
{
    sdmmc_card_t *card = malloc(sizeof(*card));
    FATFS *fs = malloc(sizeof(*fs));
    assert(card != NULL && fs != NULL);
    storage_unmount();
    const char *error = "There is no SD card";
    if (state->sd->type != SD_NONE && card_open(state->sd, card) == ESP_OK) {
        error = format_raw(card, fs);
        card_close(card);
    }
    free(fs);
    free(card);
    if (error == NULL && !storage_mount()) {
        error = "The SD card cannot be read after formatting";
    }
    return error;
}

static const char *open_file(const char *path, bool *found, uint32_t *size)
{
    *found = false;
    if (!mounted()) {
        return describe(FR_NO_FILESYSTEM);
    }
    FRESULT result = f_open(&state->file, on_card(path), FA_READ);
    if (result == FR_NO_FILE || result == FR_NO_PATH) {
        return NULL;
    }
    state->file_open = *found = result == FR_OK;
    *size = *found ? f_size(&state->file) : 0;
    return describe(result);
}

static const char *read_file(uint8_t *data, size_t capacity, size_t *length)
{
    UINT count = 0;
    FRESULT result = f_read(&state->file, data, capacity, &count);
    *length = count;
    return describe(result);
}

static const char *close_file(void)
{
    if (!state->file_open) {
        return NULL;
    }
    state->file_open = false;
    return describe(f_close(&state->file));
}

static void discard_file(void)
{
    close_file();
    if (storage_present()) {
        f_unlink(TEMPORARY);
    }
}

static FRESULT make_directories(const char *path)
{
    char directory[SETUP_PATH_MAX + 1];
    for (const char *slash = strchr(path, '/'); slash != NULL; slash = strchr(slash + 1, '/')) {
        snprintf(directory, sizeof(directory), "%.*s", (int)(slash - path), path);
        FRESULT result = f_mkdir(on_card(directory));
        if (result != FR_OK && result != FR_EXIST) {
            return result;
        }
    }
    return FR_OK;
}

static const char *create_file(const char *path, uint32_t size)
{
    if (!mounted()) {
        return describe(FR_NO_FILESYSTEM);
    }
    FRESULT result = make_directories(path);
    FILINFO *existing = malloc(sizeof(*existing));
    assert(existing != NULL);
    bool is_directory = result == FR_OK && f_stat(on_card(path), existing) == FR_OK && (existing->fattrib & AM_DIR) != 0;
    free(existing);
    if (is_directory) {
        return "There is a directory of that name on the SD card";
    }
    DWORD clusters = 0;
    FATFS *fs = NULL;
    if (result == FR_OK) {
        result = f_getfree(DRIVE, &clusters, &fs);
    }
    if (result != FR_OK) {
        return describe(result);
    }
    uint32_t cluster = fs->csize * STORAGE_BLOCK_SIZE;
    uint64_t available = (uint64_t)clusters * cluster;
    if (((uint64_t)size + cluster - 1) / cluster * cluster > available) {
        return "There is not enough space on the SD card";
    }
    result = f_open(&state->file, TEMPORARY, FA_WRITE | FA_CREATE_ALWAYS);
    if (result != FR_OK) {
        return describe(result);
    }
    state->file_open = true;
    if (size > 0) {
        result = f_expand(&state->file, size, 1);
        if (result == FR_OK) {
            result = f_sync(&state->file);
        } else if (result == FR_DENIED) {
            result = FR_OK;
        }
    }
    return describe(result);
}

static const char *write_file(const uint8_t *data, size_t length)
{
    UINT count = 0;
    FRESULT result = f_write(&state->file, data, length, &count);
    return describe(result == FR_OK && count < length ? FR_DENIED : result);
}

static const char *commit_file(const char *path)
{
    FRESULT result = f_chmod(on_card(path), 0, AM_RDO);
    if (result == FR_OK) {
        result = f_unlink(on_card(path));
    }
    if (result == FR_OK || result == FR_NO_FILE) {
        result = f_rename(TEMPORARY, on_card(path));
    }
    return describe(result);
}

static const char *list_directory(const char *path, uint32_t from, setup_entry_t *entries, size_t capacity, size_t *count,
                                  bool *more)
{
    if (!mounted()) {
        return describe(FR_NO_FILESYSTEM);
    }
    FF_DIR directory;
    FILINFO *found = malloc(sizeof(*found));
    assert(found != NULL);
    FRESULT result = f_opendir(&directory, on_card(path));
    if (result == FR_NO_PATH || result == FR_NO_FILE) {
        free(found);
        return "There is no such directory on the SD card";
    }
    uint32_t index = 0;
    while (result == FR_OK && (result = f_readdir(&directory, found)) == FR_OK && found->fname[0] != '\0') {
        if (strlen(found->fname) > SETUP_PATH_MAX || strcasecmp(found->fname, SETUP_TEMPORARY) == 0 ||
            (found->fattrib & (AM_HID | AM_SYS)) != 0) {
            continue;
        }
        if (index++ < from) {
            continue;
        }
        if (*count == capacity) {
            *more = true;
            break;
        }
        setup_entry_t *entry = &entries[(*count)++];
        strcpy(entry->name, found->fname);
        entry->size = (uint32_t)found->fsize;
        entry->is_directory = (found->fattrib & AM_DIR) != 0;
    }
    f_closedir(&directory);
    free(found);
    return describe(result);
}

static const char *remove_entry(const char *path)
{
    if (!mounted()) {
        return describe(FR_NO_FILESYSTEM);
    }
    FRESULT result = f_chmod(on_card(path), 0, AM_RDO);
    if (result == FR_OK) {
        result = f_unlink(on_card(path));
    }
    if (result == FR_NO_FILE || result == FR_NO_PATH) {
        return "There is no such file on the SD card";
    }
    if (result == FR_DENIED) {
        return "The directory is not empty";
    }
    return describe(result);
}

static void hash_start(void)
{
    mbedtls_sha256_init(&state->sha);
    ESP_ERROR_CHECK(mbedtls_sha256_starts(&state->sha, false));
}

static void hash_update(const uint8_t *data, size_t length)
{
    ESP_ERROR_CHECK(mbedtls_sha256_update(&state->sha, data, length));
}

static void hash_finish(uint8_t hash[SETUP_HASH_SIZE])
{
    ESP_ERROR_CHECK(mbedtls_sha256_finish(&state->sha, hash));
    mbedtls_sha256_free(&state->sha);
}

static bool is_locked(void)
{
    if (!allowed) {
        asked = true;
    }
    return !allowed;
}

static const char *gate(void)
{
    if (!allowed) {
        asked = true;
        return "Press the button on the dongle to allow changes to the SD card";
    }
    if (!holding) {
        if (!storage_hold()) {
            return "The PC uses an image from the SD card. End that in the app first";
        }
        holding = true;
    }
    return NULL;
}

void card_setup_allow(void)
{
    allowed = true;
}

bool card_setup_button(void)
{
    if (!asked || allowed) {
        return false;
    }
    allowed = true;
    return true;
}

bool card_setup_showing(setup_status_t *status, bool *locked)
{
    portENTER_CRITICAL(&shown);
    bool showing = state != NULL && serving;
    if (showing) {
        *status = state->setup.status;
    }
    portEXIT_CRITICAL(&shown);
    *locked = asked && !allowed;
    return showing && (*locked || holding);
}

static void setup_task(void *argument)
{
    setup_port_accept();
    state->setup.buffer = heap_caps_malloc(BUFFER_SIZE, MALLOC_CAP_DMA);
    state->setup.buffer_size = BUFFER_SIZE;
    if (state->setup.buffer != NULL) {
        serving = true;
        setup_serve(&state->setup);
        discard_file();
        if (holding) {
            f_setlabel(DRIVE STORAGE_VOLUME_LABEL);
            storage_release();
            holding = false;
        }
        asked = false;
        serving = false;
    } else {
        ESP_LOGE(TAG, "no memory for the SD card service");
    }
    while (setup_port_connected()) {
        vTaskDelay(pdMS_TO_TICKS(BEFORE_RETRY_MS));
    }
    portENTER_CRITICAL(&shown);
    state_t *ended = state;
    state = NULL;
    portEXIT_CRITICAL(&shown);
    free(ended->setup.buffer);
    free(ended);
    setup_port_stop();
    alive = false;
    vTaskDelete(NULL);
}

void card_setup_start(const board_t *the_board)
{
    board = the_board;
}

bool card_setup_open(void)
{
    if (board == NULL || alive) {
        return false;
    }
    state = calloc(1, sizeof(*state));
    if (state == NULL || !setup_port_start()) {
        free(state);
        state = NULL;
        return false;
    }
    state->sd = &board->sd;
    state->setup.operations = (setup_operations_t){
        .receive = setup_port_receive,
        .send = setup_port_send,
        .connected = setup_port_connected,
        .now_ms = now_ms,
        .card = get_card,
        .format = format,
        .open = open_file,
        .read = read_file,
        .create = create_file,
        .write = write_file,
        .close = close_file,
        .commit = commit_file,
        .discard = discard_file,
        .list = list_directory,
        .remove = remove_entry,
        .locked = is_locked,
        .gate = gate,
        .hash_start = hash_start,
        .hash_update = hash_update,
        .hash_finish = hash_finish,
    };
    state->setup.firmware = device_firmware_version();
    state->setup.board = board->name;
    state->setup.board_problem = board->problem;
    alive = true;
    if (xTaskCreatePinnedToCore(setup_task, "setup", TASK_STACK, NULL, 5, NULL, 0) != pdPASS) {
        free(state);
        state = NULL;
        setup_port_stop();
        alive = false;
    }
    return alive;
}
