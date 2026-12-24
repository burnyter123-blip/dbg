#include "ble.h"
#include "board.h"
#include "bridge.h"
#include "card_setup.h"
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
#include <string.h>

#define PARTITION_SUBTYPE_BOARD 0x40
#define CARD_REQUEST_OFFSET 3072
#define CARD_REQUEST "CARD"
#define CARD_REQUEST_SIZE 4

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

/* Whether the web flasher asks for the card setup. The request is gone before
 * anything else happens, so that it can never come back after a crash. */
static bool take_card_request(const esp_partition_t *partition)
{
    char request[CARD_REQUEST_SIZE];
    if (partition == NULL || esp_partition_read(partition, CARD_REQUEST_OFFSET, request, sizeof(request)) != ESP_OK ||
        memcmp(request, CARD_REQUEST, sizeof(request)) != 0) {
        return false;
    }
    static const char ZEROS[CARD_REQUEST_SIZE];
    esp_err_t error = esp_partition_write(partition, CARD_REQUEST_OFFSET, ZEROS, sizeof(ZEROS));
    if (error == ESP_OK) {
        error = esp_partition_read(partition, CARD_REQUEST_OFFSET, request, sizeof(request));
    }
    if (error != ESP_OK || memcmp(request, ZEROS, sizeof(request)) != 0) {
        ESP_LOGE(TAG, "no card setup, because its request cannot be cleared: %s", esp_err_to_name(error));
        return false;
    }
    return true;
}

static void read_board(board_t *board, const esp_partition_t *partition)
{
    /* On the heap, because both are only needed here. */
    json_t *json = malloc(sizeof(*json));
    char *text = malloc(BOARD_TEXT_SIZE);
    assert(json != NULL && text != NULL);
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
    const esp_partition_t *partition =
        esp_partition_find_first(ESP_PARTITION_TYPE_DATA, PARTITION_SUBTYPE_BOARD, "board");
    bool card_requested = take_card_request(partition);
    static board_t board;
    read_board(&board, partition);
    if (card_requested) {
        card_setup_start(&board);
        return;
    }
    device_set_board(&board);
    start_nvs();
    bridge_init();
    storage_init(&board.sd);
    layout_init(storage_present() ? STORAGE_ROOT : NULL);
    /* The screen comes first: from here on it shows everything that happens. */
    display_start(&board.display, &board.led, display_device_status);
    bridge_start();
    usb_start();
    ble_start(board.button);
}
