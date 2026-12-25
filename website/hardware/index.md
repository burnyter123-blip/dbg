# Boards

The firmware is the same for all boards. You choose the board when you [flash it](/flash), and the flasher writes its pins next to the firmware.

## Ready to use

These three can be bought as they are. They are USB sticks with a display and a microSD slot. We have only tested the first one.

<BoardList />

::: info Links to shops
We earn nothing from these links. Shops change what they sell under an address, so compare the name and the picture before you buy.
:::

## What another board needs

| Part | Requirement |
|---|---|
| Chip | ESP32-S3. Others do not work. |
| Flash | 4 MB or more. PSRAM is not needed. |
| USB | The USB port of the chip itself, on GPIO 19 and 20 |
| microSD slot | Needed for the agent, for typing text and for the rescue system |
| Button | The BOOT button is enough |
| Display | ST7735 or ST7789 with SPI, 160 x 80 to 320 x 320 pixels. Optional. |
| LED | APA102 or WS2812. Optional. |

If your board has all this, enter its pins in the [flasher](/flash). [Board settings](/hardware/custom) explains each value. You can also [build one yourself](/hardware/build-your-own) from a development board and modules.

The M5Stack Cardputer fits this list according to [its documentation](https://docs.m5stack.com/en/core/Cardputer). We have not tried it. It has a battery, so it does not switch off when you unplug it.

## Boards that do not fit

| Board | Why |
|---|---|
| [LILYGO T-Display-S3](https://github.com/Xinyuan-LilyGO/T-Display-S3) | Its display has a parallel bus instead of SPI, and it has no card slot. |
| [M5Stack AtomS3](https://docs.m5stack.com/en/core/AtomS3) | Its display has 128 x 128 pixels and another controller, and it has no card slot. |
| [Adafruit ESP32-S3 Reverse TFT Feather](https://learn.adafruit.com/esp32-s3-reverse-tft-feather) | It has no card slot, and a pin that the settings do not know must turn on its display. |
| Boards with an ESP32-C3 or ESP32-C6, such as the Waveshare ESP32-C6-GEEK | The USB port of these chips [can only be a serial port](https://docs.espressif.com/projects/esp-idf/en/v5.5.3/esp32c6/api-guides/usb-serial-jtag-console.html), not a keyboard or a drive. |
| Boards whose only socket belongs to a USB-to-serial chip | The PC sees that chip and not the ESP32-S3. |
