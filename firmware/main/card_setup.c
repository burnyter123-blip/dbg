#include "card_setup.h"

#include "card.h"
#include "clock.h"
#include "device.h"
#include "diskio_impl.h"
#include "diskio_sdmmc.h"
#include "display.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_system.h"
#include "ff.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "mbedtls/sha256.h"
#include "setup.h"
#include "setup_port.h"
#include "storage.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define DRIVE_NUMBER 0
#define DRIVE "0:"
#define TEMPORARY DRIVE "/" SETUP_TEMPORARY
#define BUFFER_SIZE (32 * 1024)
#define SMALLEST_CARD_SECTORS (64 * 1024 * 1024 / STORAGE_BLOCK_SIZE)
#define ALIGNMENT_SECTORS (4 * 1024 * 1024 / STORAGE_BLOCK_SIZE)
#define TASK_STACK 8192
#define BEFORE_RESTART_MS 1000

static const char *TAG = "card setup";

typedef struct {
    setup_t setup;
    const board_sd_t *sd;
    sdmmc_card_t card;
    bool card_open;
    bool mounted;
    FATFS fs;
    FIL file;
    bool file_open;
    mbedtls_sha256_context sha;
} state_t;

static state_t *state;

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

static void unmount(void)
{
    f_mount(NULL, DRIVE, 0);
    state->mounted = false;
}

static FRESULT mount(void)
{
    FRESULT result = f_mount(&state->fs, DRIVE, 1);
    if (result == FR_OK && state->fs.fs_type != FS_FAT32) {
        result = FR_NO_FILESYSTEM;
    }
    state->mounted = result == FR_OK;
    if (!state->mounted) {
        unmount();
    }
    return result;
}

static void close_card(void)
{
    if (state->card_open) {
        unmount();
        ff_diskio_unregister(DRIVE_NUMBER);
        card_close(&state->card);
        state->card_open = false;
    }
}

static void look_for_card(void)
{
    if (state->sd->type == SD_NONE) {
        return;
    }
    if (state->card_open && sdmmc_get_status(&state->card) != ESP_OK) {
        close_card();
    }
    if (!state->card_open) {
        esp_err_t error = card_open(state->sd, &state->card);
        if (error != ESP_OK) {
            ESP_LOGW(TAG, "no SD card: %s", esp_err_to_name(error));
            return;
        }
        ff_diskio_register_sdmmc(DRIVE_NUMBER, &state->card);
        state->card_open = true;
    }
    if (!state->mounted && mount() == FR_OK) {
        f_unlink(TEMPORARY);
    }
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
    look_for_card();
    if (!state->card_open) {
        return;
    }
    info->size = (uint64_t)state->card.csd.capacity * STORAGE_BLOCK_SIZE;
    info->card = state->mounted && read_free(&info->free) == FR_OK ? SETUP_CARD_READY : SETUP_CARD_UNREADABLE;
}

static const char *format(void)
{
    look_for_card();
    if (!state->card_open) {
        return "There is no SD card";
    }
    if (state->card.csd.capacity < SMALLEST_CARD_SECTORS) {
        return "The SD card is too small for FAT32. It needs at least 64 MB";
    }
    unmount();
    const MKFS_PARM options = {.fmt = FM_FAT32, .n_fat = 2, .align = ALIGNMENT_SECTORS};
    FRESULT result = f_mkfs(DRIVE, &options, state->setup.buffer, state->setup.buffer_size);
    if (result == FR_OK) {
        result = mount();
    }
    if (result == FR_OK) {
        result = f_setlabel(DRIVE STORAGE_VOLUME_LABEL);
    }
    return describe(result);
}

static const char *open_file(const char *path, bool *found, uint32_t *size)
{
    *found = false;
    if (!state->mounted) {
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
    if (state->mounted) {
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
    if (!state->mounted) {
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
    uint64_t available = 0;
    if (result == FR_OK) {
        result = read_free(&available);
    }
    if (result != FR_OK) {
        return describe(result);
    }
    uint32_t cluster = state->fs.csize * STORAGE_BLOCK_SIZE;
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
    if (!state->mounted) {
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
    if (!state->mounted) {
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

static void show_setup(screen_t *screen, led_color_t *led)
{
    screen_compose_setup(&state->setup.status, state->setup.firmware, screen);
    *led = screen_setup_led(&state->setup.status);
}

static void setup_task(void *argument)
{
    do {
        setup_port_accept();
    } while (!setup_serve(&state->setup));
    if (state->mounted) {
        FRESULT result = f_setlabel(DRIVE STORAGE_VOLUME_LABEL);
        if (result != FR_OK) {
            ESP_LOGE(TAG, "the label was not set: FatFs error %d", result);
        }
    }
    close_card();
    vTaskDelay(pdMS_TO_TICKS(BEFORE_RESTART_MS));
    setup_port_stop();
    esp_restart();
}

void card_setup_start(const board_t *board)
{
    state = calloc(1, sizeof(*state));
    uint8_t *buffer = heap_caps_malloc(BUFFER_SIZE, MALLOC_CAP_DMA);
    assert(state != NULL && buffer != NULL);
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
        .hash_start = hash_start,
        .hash_update = hash_update,
        .hash_finish = hash_finish,
    };
    state->setup.firmware = device_firmware_version();
    state->setup.board = board->name;
    state->setup.board_problem = board->problem;
    state->setup.buffer = buffer;
    state->setup.buffer_size = BUFFER_SIZE;
    display_start(&board->display, &board->led, show_setup);
    setup_port_start();
    BaseType_t created = xTaskCreatePinnedToCore(setup_task, "setup", TASK_STACK, NULL, 5, NULL, 0);
    assert(created == pdPASS);
}
