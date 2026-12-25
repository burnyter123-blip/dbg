# Board settings

The settings tell the firmware what is connected to which pin. The [flasher](/flash) writes them into a small part of the flash memory of their own. You can change them later without writing the firmware again.

## Fill in the form

1. Open the [flasher](/flash) and choose “Another board with an ESP32-S3”.
2. Start from the board that is most like yours.
3. Look up the pins in the schematic of your board. The form tells you when a pin cannot be used or is used twice.
4. Use “Save as a file” to keep your settings or to give them to others.

## General

| Setting | Meaning |
|---|---|
| `name` | Any name, up to 40 bytes |
| `button` | GPIO of the button. It must connect to ground when pressed. BOOT is 0. |
| `display`, `led`, `sd` | The parts below, or `null` if the board does not have them |

## Display

| Setting | Meaning |
|---|---|
| `driver` | `st7735` or `st7789` |
| `width`, `height` | Size in pixels as you look at it, so with the long side as width. 160 x 80 to 320 x 320. |
| `offset_x`, `offset_y` | Where the picture begins in the memory of the controller. Needed for panels that are smaller than what the controller can drive. |
| `swap_xy` | Turns the picture by 90 degrees |
| `mirror_x`, `mirror_y` | Mirrors it. Both together turn it by 180 degrees. |
| `bgr` | The panel has blue and red the other way round |
| `invert` | The panel shows inverted colours without this |
| `clock_mhz` | Speed of the SPI bus, 1 to 80 |
| `mosi`, `clk`, `dc` | Pins that every display needs |
| `cs`, `reset`, `backlight` | Pins that may be missing, then `-1` |
| `backlight_on` | `1` if the backlight is on at a high level, `0` for a low one |

The picture has 160 x 80 pixels. On a larger display it is enlarged by a whole number and centred, with a black border.

### When the display is wrong

| You see | Change |
|---|---|
| Nothing, not even light | `backlight` and `backlight_on` |
| Light, but no picture | `mosi`, `clk`, `cs`, `dc`, `reset`, `driver` |
| A picture that is mirrored or upside down | `mirror_x`, `mirror_y` |
| A picture that stands on its side | `swap_xy` |
| A shifted picture, or coloured dots along an edge | `offset_x`, `offset_y` |
| White where black should be | `invert` |
| Red instead of blue | `bgr` |
| Wrong pixels here and there | A lower `clock_mhz` |

Then bring the board into flashing mode and write “Only the board settings”.

## LED

`type` is `ws2812` with the pin `data`, or `apa102` with the pins `data` and `clock`.

## SD card

`type` is one of these:

- `sdmmc` with `clk`, `cmd` and `d0` to `d3`. If only one data line is connected, set `d1`, `d2` and `d3` to `-1`.
- `spi` with `clk`, `mosi`, `miso` and `cs`.

## As JSON

This is the T-Dongle-S3. The firmware uses these settings if a board has none.

<BoardJson id="lilygo-t-dongle-s3" />

All keys must be there, and unknown ones are refused. Together they may have 2048 bytes.

## Add a board to this website

Add a file to <Source path="docs/boards" />. It holds the settings, the picture, the links and the sources of the values. `pnpm test` checks it, and so do the tests of the firmware.
