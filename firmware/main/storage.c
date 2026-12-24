#include "storage.h"

#include "driver/gpio.h"
#include "driver/sdmmc_host.h"
#include "driver/sdspi_host.h"
#include "driver/spi_master.h"
#include "ff.h"
#include "diskio_sdmmc.h"
#include "esp_attr.h"
#include "esp_log.h"
#include "esp_vfs_fat.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"
#include "sdmmc_cmd.h"
#include "tusb.h"
#include <ctype.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

#define IMAGE_NAME_SIZE 33
#define NO_FILE (-1)
/* The display has SPI2. */
#define SPI_HOST_SD SPI3_HOST
#define NVS_NAMESPACE "storage"
#define NVS_BOOT_IMAGE "boot_image"

static const char *TAG = "storage";

static sdmmc_card_t *card;

/* Read before the PC asks for it. */
#define AHEAD_BLOCKS (CFG_TUD_MSC_EP_BUFSIZE / STORAGE_BLOCK_SIZE)
static struct {
    uint32_t block, blocks;
    bool ready;
    WORD_ALIGNED_ATTR uint8_t data[CFG_TUD_MSC_EP_BUFSIZE];
} ahead;
static uint32_t next_block;
static TaskHandle_t ahead_task;
static void read_ahead(void *argument);
static bool label_wrong;

static StaticSemaphore_t lock_storage;
static SemaphoreHandle_t lock;
static medium_t medium;
static char image_name[IMAGE_NAME_SIZE] = "none";
static int image_file = NO_FILE;
static uint32_t block_count;

static bool read_label(char *label)
{
    char drive[3] = {(char)('0' + ff_diskio_get_pdrv_card(card)), ':', '\0'};
    return f_getlabel(drive, label, NULL) == FR_OK;
}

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

static const char *show_file(const char *name);

static esp_err_t mount_sdmmc(const board_sd_t *sd, const esp_vfs_fat_mount_config_t *mount)
{
    const sdmmc_host_t host = SDMMC_HOST_DEFAULT();
    sdmmc_slot_config_t slot = SDMMC_SLOT_CONFIG_DEFAULT();
    slot.width = sd->d1 == BOARD_NO_PIN ? 1 : 4;
    slot.clk = sd->clk;
    slot.cmd = sd->cmd;
    slot.d0 = sd->d0;
    slot.d1 = sd->d1;
    slot.d2 = sd->d2;
    slot.d3 = sd->d3;
    slot.flags |= SDMMC_SLOT_FLAG_INTERNAL_PULLUP;
    return esp_vfs_fat_sdmmc_mount(STORAGE_ROOT, &host, &slot, mount, &card);
}

static esp_err_t mount_sdspi(const board_sd_t *sd, const esp_vfs_fat_mount_config_t *mount)
{
    const spi_bus_config_t bus = {
        .mosi_io_num = sd->mosi,
        .miso_io_num = sd->miso,
        .sclk_io_num = sd->clk,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
    };
    ESP_ERROR_CHECK(spi_bus_initialize(SPI_HOST_SD, &bus, SPI_DMA_CH_AUTO));
    ESP_ERROR_CHECK(gpio_pullup_en(sd->miso));
    sdmmc_host_t host = SDSPI_HOST_DEFAULT();
    host.slot = SPI_HOST_SD;
    sdspi_device_config_t slot = SDSPI_DEVICE_CONFIG_DEFAULT();
    slot.host_id = SPI_HOST_SD;
    slot.gpio_cs = sd->cs;
    return esp_vfs_fat_sdspi_mount(STORAGE_ROOT, &host, &slot, mount, &card);
}

void storage_init(const board_sd_t *sd)
{
    lock = xSemaphoreCreateMutexStatic(&lock_storage);
    static StaticTask_t tcb;
    static StackType_t stack[3072];
    ahead_task = xTaskCreateStaticPinnedToCore(read_ahead, "card", sizeof(stack), NULL, 6, stack, &tcb, 0);
    if (sd->type == SD_NONE) {
        return;
    }
    const esp_vfs_fat_mount_config_t mount = {.format_if_mount_failed = false, .max_files = 4};
    esp_err_t error = sd->type == SD_SPI ? mount_sdspi(sd, &mount) : mount_sdmmc(sd, &mount);
    if (error != ESP_OK) {
        ESP_LOGW(TAG, "no usable SD card: %s", esp_err_to_name(error));
        card = NULL;
        return;
    }
    char label[34] = ""; /* the most f_getlabel() writes */
    label_wrong = !read_label(label) || strcmp(label, STORAGE_VOLUME_LABEL) != 0;
    strcpy(image_name, "agent");
    block_count = card->csd.capacity;
    medium.present = true;
    char boot_image[IMAGE_NAME_SIZE];
    if (recall_boot_image(boot_image)) {
        const char *problem = show_file(boot_image);
        if (problem != NULL) {
            ESP_LOGW(TAG, "%s: %s", boot_image, problem);
        }
        storage_reconnected();
    }
}

bool storage_present(void)
{
    return card != NULL;
}

bool storage_label_wrong(void)
{
    return label_wrong;
}

const char *storage_image(void)
{
    /* Readers may see a name that is being replaced, never one without end. */
    return image_name;
}

bool storage_boot_mode(void)
{
    return image_file != NO_FILE;
}

static bool valid_name(const char *name)
{
    size_t length = strlen(name);
    if (length == 0 || length >= IMAGE_NAME_SIZE) {
        return false;
    }
    for (; *name != '\0'; name++) {
        if (!isalnum((unsigned char)*name) && *name != '-' && *name != '_') {
            return false;
        }
    }
    return true;
}

static void show(const char *name, int file, uint32_t blocks)
{
    xSemaphoreTake(lock, portMAX_DELAY);
    if (image_file != NO_FILE) {
        close(image_file);
    }
    image_file = file;
    block_count = blocks;
    ahead.ready = false;
    ahead.blocks = 0;
    memset(image_name, 0, sizeof(image_name));
    strcpy(image_name, name);
    medium_replace(&medium, blocks > 0);
    xSemaphoreGive(lock);
}

static const char *show_file(const char *name)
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
    show(name, file, (uint32_t)status.st_size / STORAGE_BLOCK_SIZE);
    remember_boot_image(name);
    return NULL;
}

const char *storage_set_image(const char *name)
{
    if (strcmp(name, image_name) == 0) {
        return NULL;
    }
    if (strcmp(name, "none") == 0) {
        show(name, NO_FILE, 0);
        remember_boot_image(NULL);
        return NULL;
    }
    if (card == NULL) {
        return "there is no SD card";
    }
    if (strcmp(name, "agent") == 0) {
        show(name, NO_FILE, card->csd.capacity);
        remember_boot_image(NULL);
        return NULL;
    }
    return show_file(name);
}

void storage_eject(void)
{
    storage_set_image(storage_boot_mode() ? "agent" : "none");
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
    if (image_file == NO_FILE) {
        return sdmmc_read_sectors(card, buffer, block, blocks) == ESP_OK;
    }
    size_t length = blocks * STORAGE_BLOCK_SIZE;
    return lseek(image_file, (off_t)block * STORAGE_BLOCK_SIZE, SEEK_SET) >= 0 &&
           read(image_file, buffer, length) == (ssize_t)length;
}

/* While the USB sends one piece, the next one already comes from the card. */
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
