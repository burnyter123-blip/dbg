<script setup>
import { presets } from '../.vitepress/theme/boards.mjs'

const { board } = presets.find((entry) => entry.id === 'diy-devkitc-1')
const { display, sd } = board
const rows = [
  ['microSD', 'CS', sd.cs], ['microSD', 'CLK or SCK', sd.clk], ['microSD', 'MOSI or DI', sd.mosi], ['microSD', 'MISO or DO', sd.miso],
  ['Display', 'DC', display.dc], ['Display', 'CS', display.cs], ['Display', 'MOSI or SDA', display.mosi],
  ['Display', 'CLK or SCL', display.clk], ['Display', 'BL', display.backlight], ['Display', 'RST', display.reset],
]
</script>

# Build your own

You can put the dongle together from an ESP32-S3 board and a few modules. This page lists what you need besides the board and shows one example.

## What you need

### A board with the right USB port

- An ESP32-S3 with at least 4 MB of flash. PSRAM is not needed.
- The port must be the one of the chip itself, on GPIO 19 and 20. Many boards have two sockets. The right one is usually labelled “USB”, the other one “UART” or “COM”.
- The PC powers the board over this port. No other supply is needed.

### A microSD slot

The card carries the agent, the keyboard layouts and the rescue system, so you will want one. Without a card, only the mouse and single keys or key combinations work. The dongle cannot type text.

| Connection | Signals | Wires with 3.3 V and ground |
|---|---|---|
| SPI | CLK, MOSI, MISO, CS | 6 |
| SDMMC with one data line | CLK, CMD, D0 | 5 |
| SDMMC with four data lines | CLK, CMD, D0, D1, D2, D3 | 8 |

SPI is the easiest to wire. SDMMC can be faster, which you notice when the rescue system loads.

::: danger 3.3 V only
The pins of the ESP32-S3 do not tolerate 5 V. Use a module that works with 3.3 V, and power it from the 3.3 V pin. Many cheap modules have a voltage regulator and are made for 5 V.
:::

### A button

The BOOT button of the board, on GPIO 0, is enough. It starts the flashing mode, allows pairing and forgets paired devices.

### A display, if possible

The dongle works without one, but we recommend it. It shows openly what the dongle does, and which name it has when you pair.

It needs an ST7735 or ST7789 controller, SPI and at least 160 x 80 pixels. MOSI, CLK and DC must be connected. CS, RST and the backlight can be left out if the module does not need them, so there are 3 to 6 signals.

### An LED, if you like

A WS2812 needs one signal, an APA102 two. Many boards have a WS2812 already.

## Pins to avoid

| GPIO | Why |
|---|---|
| 19, 20 | USB. Refused. |
| 22 to 25 | Do not exist. Refused. |
| 26 to 32 | Flash memory. Refused. |
| 33 to 37 | Used by octal PSRAM on some boards, for example with an ESP32-S3R8 |
| 0, 3, 45, 46 | Read when the chip starts. What is connected must not change their level. |
| 43, 44 | Serial log |

## Example: ESP32-S3-DevKitC-1

::: warning Not tested by us
We have not built this. The pins come from the [documentation of the board](https://docs.espressif.com/projects/esp-dev-kits/en/latest/esp32s3/esp32-s3-devkitc-1/user_guide_v1.1.html), and the display values assume a common 2 inch module with 240 x 320 pixels and an ST7789. Yours may need other values.
:::

All wires go to the row of pins on the left side, where these pins are free:

<table>
  <thead><tr><th>Module</th><th>Its pin</th><th>Pin on the board</th></tr></thead>
  <tbody>
    <tr><td>Both</td><td>VCC or 3V3</td><td>3V3</td></tr>
    <tr><td>Both</td><td>GND</td><td>G</td></tr>
    <tr v-for="[module, name, pin] in rows" :key="module + name"><td>{{ module }}</td><td>{{ name }}</td><td>{{ pin }}</td></tr>
  </tbody>
</table>

<WiringDrawing />

The LED on the board is already connected, to GPIO 38 in version 1.1. Version 1.0 has it on GPIO 48. The board has two USB sockets: plug the one labelled USB into the PC.

To use the example, open the [flasher](/flash), choose “Another board with an ESP32-S3” and start from “Do-it-yourself example”. These are its settings:

<BoardJson id="diy-devkitc-1" />
