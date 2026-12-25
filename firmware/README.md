# dbg-device firmware

ESP-IDF v5.5 firmware for ESP32-S3 boards with native USB and at least 4 MB of
flash. The protocol is in `../ARCHITECTURE.md`, section 6.1.

## Build

```sh
. ~/.espressif/esp-idf/v5.5.3/export.sh
idf.py build
idf.py size
```

ESP-IDF makes `sdkconfig` from `sdkconfig.defaults` once. Delete it after the
defaults changed.

`./package.sh` builds from scratch and writes the files of a release, with
`firmware.json` for the web flasher, to `dist/`.

## Board

Pins, display, LED and card slot come from a JSON text in the flash partition
`board` (section 3 of `../ARCHITECTURE.md`). While it is erased, the firmware
runs on the LILYGO T-Dongle-S3. The web flasher writes it. By hand:

```sh
parttool.py -p /dev/ttyACM0 write_partition --partition-name board --input board.bin
```

`board.bin` is the JSON text, filled up to 4096 bytes with 0xFF. If the device
cannot use it, it starts without display, LED and card; the log and
`board_problem` in `get_status` say why.

## Flash

Hold BOOT while plugging the dongle in. It then shows up as `303a:1001`, usually
`/dev/ttyACM0`. Always name the port, since other boards may be connected:

```sh
idf.py -p /dev/ttyACM0 flash
```

This keeps the paired devices and the board partition. Unplug it and plug it in
again without BOOT. Logs are on UART0, 115200 baud, TX GPIO43 and RX GPIO44: on
the T-Dongle-S3 that is the Qwiic connector.

## Host tests

```sh
cmake -S host_test -B build_host && cmake --build build_host
ctest --test-dir build_host --output-on-failure
```

They need `libxkbcommon-dev`: `test_layout` decodes the key strokes with the
keymaps of a Linux desktop. `build_host/test_screen DIRECTORY` also writes the
LCD screens as images into an existing directory.

## SD card

FAT32 with the volume label `RDBG`. The web flasher fills it in the board, see
*Card setup* in `../ARCHITECTURE.md`, section 4.5; otherwise the device never writes
to it. For a card in a reader, the script copies the files in `../sdcard/files`, the agents from `../rdbg/build.sh` and the
rescue system from `../rescue/build.sh`; build those two first:

```sh
../sdcard/make_card.sh /media/$USER/RDBG      # fill a mounted card
../sdcard/make_card.sh --image rdbg.img       # or create an image to write yourself
```

- `layouts/de.txt`, `layouts/us.txt`: which keys print a character. The format
  is explained in the files. Text with a character that is not listed is refused.
- `rdbg.sh`: opens a terminal on Linux and starts the agent in it.
- `rdbg.exe`, `rdbg-linux.com`, `rdbg-wayland.com`: the agents for Windows and
  Linux. Linux desktops only let files named `.exe`, `.com` or `.bat` run from a
  FAT drive.
- `images/NAME.img`: raw images that `set_msc_image` shows to the PC instead of
  the card, such as `rescue.img`.
- `tools/`: your own programs for the rescue system.

The device keeps the layout it uses in memory: restart it after changing the
card. What it types to start the agent comes from the app.
