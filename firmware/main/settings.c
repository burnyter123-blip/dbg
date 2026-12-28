#include "settings.h"

#include "esp_check.h"
#include "esp_log.h"
#include "nvs_flash.h"

static nvs_handle_t nvs;

void settings_init(void)
{
    esp_err_t error = nvs_flash_init();
    if (error == ESP_ERR_NVS_NO_FREE_PAGES || error == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        error = nvs_flash_init();
    }
    ESP_ERROR_CHECK(error);
    ESP_ERROR_CHECK(nvs_open("rdbg", NVS_READWRITE, &nvs));
}

bool settings_load(const char *key, void *data, size_t size)
{
    return nvs_get_blob(nvs, key, data, &size) == ESP_OK;
}

void settings_save(const char *key, const void *data, size_t size)
{
    esp_err_t error = nvs_set_blob(nvs, key, data, size);
    if (error == ESP_OK) {
        error = nvs_commit(nvs);
    }
    if (error != ESP_OK) {
        ESP_LOGE("settings", "%s was not saved: %s", key, esp_err_to_name(error));
    }
}
