#include "ble.h"
#include "bootstrap.h"
#include "bridge.h"
#include "display.h"
#include "esp_check.h"
#include "nvs_flash.h"
#include "storage.h"
#include "usb.h"

static void start_nvs(void)
{
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        error = nvs_flash_init();
    }
    ESP_ERROR_CHECK(error);
}

void app_main(void)
{
    start_nvs();
    bridge_init();
    storage_init();
    bootstrap_init(storage_present() ? STORAGE_ROOT : NULL);
    /* The screen comes first: from here on it shows everything that happens. */
    display_start();
    bridge_start();
    usb_start();
    ble_start();
}
