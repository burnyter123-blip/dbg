#include "ble.h"
#include "board.h"
#include "bridge.h"
#include "device.h"
#include "display.h"
#include "esp_check.h"
#include "esp_log.h"
#include "esp_partition.h"
#include "layout.h"
#include "nvs_flash.h"
#include "storage.h"
#include "usb.h"
#include <assert.h>
#include <stdlib.h>

#define PARTITION_SUBTYPE_BOARD 0x40

static const char *TAG = "main";

static void start_nvs(void)
{
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        error = nvs_flash_init();
    }
    ESP_ERROR_CHECK(error);
}

static void read_board(board_t *board)
{
    /* On the heap, because both are only needed here. */
    json_t *json = malloc(sizeof(*json));
    char *text = malloc(BOARD_TEXT_SIZE);
    assert(json != NULL && text != NULL);
    const esp_partition_t *partition =
        esp_partition_find_first(ESP_PARTITION_TYPE_DATA, PARTITION_SUBTYPE_BOARD, "board");
    if (partition != NULL && esp_partition_read(partition, 0, text, BOARD_TEXT_SIZE) == ESP_OK) {
        board_read(board, json, text);
    } else {
        board_set_problem(board, "the partition \"board\" cannot be read");
    }
    free(text);
    free(json);
    if (board->problem[0] != '\0') {
        ESP_LOGE(TAG, "starting without display, LED and SD card: %s", board->problem);
    }
}

void app_main(void)
{
    static board_t board;
    read_board(&board);
    device_set_board(&board);
    start_nvs();
    bridge_init();
    storage_init(&board.sd);
    layout_init(storage_present() ? STORAGE_ROOT : NULL);
    /* The screen comes first: from here on it shows everything that happens. */
    display_start(&board.display, &board.led);
    bridge_start();
    usb_start();
    ble_start(board.button);
}
