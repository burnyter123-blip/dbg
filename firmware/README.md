# dbg-device firmware

ESP-IDF v5.5 firmware for the LILYGO T-Dongle-S3. The protocol is in
`../ARCHITECTURE.md`, section 6.1.

## Build

```sh
. ~/.espressif/esp-idf/v5.5.3/export.sh
idf.py build
idf.py size
```

## Flash

Hold BOOT while plugging the dongle in. It then shows up as `303a:1001`, usually
`/dev/ttyACM0`. Always name the port, since other boards may be connected:

```sh
idf.py -p /dev/ttyACM0 flash
```

Unplug it and plug it in again without BOOT. Logs are on UART0, 115200 baud, on
the Qwiic connector (TX GPIO43, RX GPIO44).

## Host tests

```sh
cmake -S host_test -B build_host && cmake --build build_host
ctest --test-dir build_host --output-on-failure
```

They need `libxkbcommon-dev`: `test_layout` decodes the key strokes with the
keymaps of a Linux desktop. `build_host/test_bootstrap linux-run linux de` prints
the key strokes of a payload. `build_host/test_screen DIRECTORY` also writes the LCD screens as images.

## SD card

FAT32 with the volume label `RDBG`. The device never writes to it. Its files are
in `../sdcard/card`; the script adds the agents from `../rdbg/dist` (or `$AGENTS`):

```sh
../sdcard/make_card.sh /media/$USER/RDBG      # fill a mounted card
../sdcard/make_card.sh --image rdbg.img       # or create an image to write yourself
```

- `layouts/de.txt`, `layouts/us.txt`: which keys print a character. The format
  is explained in the files. Text with a character that is not listed is refused.
- `payloads/ID.json`: `name`, `os` and up to 16 `steps`, each one of
  `{"keys": ["win", "r"]}`, `{"text": "..."}`, `{"delay": 500}`. At most 2047
  bytes. A payload is checked as a whole before the first key is pressed, and
  Enter is only allowed as the last step: prompts that follow are answered by
  the person at the PC. A Windows Run command has at most 259 characters.
- `rdbg.sh`: opens a terminal on Linux and starts the agent in it.
- `rdbg-linux.com`: the same file as `rdbg`. Linux desktops only let files named
  `.exe`, `.com` or `.bat` run from a FAT drive.
- Extra drives for `set_msc_image` are raw images in `images/NAME.img`.

The device reads payloads anew each time, but a layout only once: restart it
after changing the card.
