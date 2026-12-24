idf_component_register(SRCS "main.c" "bridge.c" "ble.c" "device.c" "display.c"
                            "card.c" "card_setup.c" "setup_port.c" "storage.c" "usb.c" "usb_descriptors.c" "usb_msc.c"
                       PRIV_REQUIRES core bootstrap bt nvs_flash usb fatfs sdmmc esp_driver_sdmmc esp_driver_sdspi
                                     esp_driver_gpio esp_driver_spi esp_driver_rmt esp_lcd esp_partition esp_timer
                                     esp_app_format mbedtls
                       # TinyUSB calls back into files that nothing else refers to.
                       WHOLE_ARCHIVE)

# TinyUSB is configured by the application that uses it.
idf_component_get_property(tinyusb_library espressif__tinyusb COMPONENT_LIB)
target_include_directories(${tinyusb_library} PUBLIC "tinyusb_config")
