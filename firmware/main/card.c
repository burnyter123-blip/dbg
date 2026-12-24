#include "card.h"

#include "driver/gpio.h"
#include "driver/sdmmc_host.h"
#include "driver/sdspi_host.h"
#include "driver/spi_master.h"
#include "esp_vfs_fat.h"

/* The display has SPI2. */
#define SPI_HOST_SD SPI3_HOST

static sdmmc_slot_config_t sdmmc_slot(const board_sd_t *sd)
{
    sdmmc_slot_config_t slot = SDMMC_SLOT_CONFIG_DEFAULT();
    slot.width = sd->d1 == BOARD_NO_PIN ? 1 : 4;
    slot.clk = sd->clk;
    slot.cmd = sd->cmd;
    slot.d0 = sd->d0;
    slot.d1 = sd->d1;
    slot.d2 = sd->d2;
    slot.d3 = sd->d3;
    slot.flags |= SDMMC_SLOT_FLAG_INTERNAL_PULLUP;
    return slot;
}

static sdspi_device_config_t sdspi_slot(const board_sd_t *sd)
{
    static bool bus_started;
    if (!bus_started) {
        const spi_bus_config_t bus = {
            .mosi_io_num = sd->mosi,
            .miso_io_num = sd->miso,
            .sclk_io_num = sd->clk,
            .quadwp_io_num = -1,
            .quadhd_io_num = -1,
        };
        ESP_ERROR_CHECK(spi_bus_initialize(SPI_HOST_SD, &bus, SPI_DMA_CH_AUTO));
        ESP_ERROR_CHECK(gpio_pullup_en(sd->miso));
        bus_started = true;
    }
    sdspi_device_config_t slot = SDSPI_DEVICE_CONFIG_DEFAULT();
    slot.host_id = SPI_HOST_SD;
    slot.gpio_cs = sd->cs;
    return slot;
}

static sdmmc_host_t host_of(const board_sd_t *sd)
{
    if (sd->type == SD_SDMMC) {
        return (sdmmc_host_t)SDMMC_HOST_DEFAULT();
    }
    sdmmc_host_t host = SDSPI_HOST_DEFAULT();
    host.slot = SPI_HOST_SD;
    return host;
}

esp_err_t card_mount(const board_sd_t *sd, const char *root, sdmmc_card_t **card)
{
    const esp_vfs_fat_mount_config_t mount = {.format_if_mount_failed = false, .max_files = 4};
    const sdmmc_host_t host = host_of(sd);
    if (sd->type == SD_SPI) {
        const sdspi_device_config_t slot = sdspi_slot(sd);
        return esp_vfs_fat_sdspi_mount(root, &host, &slot, &mount, card);
    }
    const sdmmc_slot_config_t slot = sdmmc_slot(sd);
    return esp_vfs_fat_sdmmc_mount(root, &host, &slot, &mount, card);
}

esp_err_t card_open(const board_sd_t *sd, sdmmc_card_t *card)
{
    sdmmc_host_t host = host_of(sd);
    esp_err_t error = host.init();
    if (error != ESP_OK) {
        return error;
    }
    if (sd->type == SD_SPI) {
        const sdspi_device_config_t slot = sdspi_slot(sd);
        error = sdspi_host_init_device(&slot, &host.slot);
        if (error != ESP_OK) {
            return error;
        }
    } else {
        const sdmmc_slot_config_t slot = sdmmc_slot(sd);
        error = sdmmc_host_init_slot(host.slot, &slot);
    }
    if (error == ESP_OK) {
        error = sdmmc_card_init(&host, card);
    }
    if (error != ESP_OK) {
        host.deinit_p(host.slot);
    }
    return error;
}

void card_close(sdmmc_card_t *card)
{
    card->host.deinit_p(card->host.slot);
}
