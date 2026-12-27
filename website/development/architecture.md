# Architecture

```
PC                            Dongle                 Phone or computer      
┌───────────────┐    USB    ┌──────────┐ Bluetooth ┌──────────────────────────────┐
│ Agent         │ ◄───────► │ Firmware │ ◄───────► │ App                          │
│ Windows, Linux│           │ ESP32-S3 │           │ with the assistant and tools │
└───────────────┘           └──────────┘           └──────────────────────────────┘
        ▲                                                      ▲
        └──────────────── encrypted end to end ────────────────┘
```

## Dongle

Many boards have no memory besides the 512 KB in the chip, so the dongle sends data on at once and collects nothing.

### Relay

Bytes go from the USB serial port to Bluetooth and back. The app and the agent encrypt them, so the dongle cannot read them.

### Keyboard, mouse and drive

The app sends commands as JSON on a second Bluetooth channel. Text is typed with a layout from `layouts/keyboards.pack` on the SD card.

The drive is a read-only FAT16 volume named `RDBG` that the firmware makes up from the files in the directory `drive` of the card. The PC never reads a block of the card itself. In rescue mode the drive is a DVD drive with `images/rescue.iso`. After the rescue system has started, it is made up from the directory `tools` until a PC sets the dongle up again.

### Images

With an [image](/guide/images) in, the drive shows a file from `images` on the card. A USB stick has blocks of 512 bytes. A DVD drive has blocks of 2048 bytes and also answers the table of contents, the configuration, the media event and the capabilities. Without `as`, an `.iso` whose first sector has a partition table goes in as a stick, any other `.iso` as a DVD. The dongle reads across the pieces of a split image. What is in, and as what, is kept in the flash until it is taken out or the PC ejects it.

### Network card

The chip has four endpoints towards the PC besides the control endpoint, and serial port, keyboard and drive use all of them. A network card needs two, so it replaces the serial port while it is on. The agent then connects to TCP port 4007 of the dongle, which accepts this on the card only, never from the Wi-Fi.

The dongle joins the [Wi-Fi](/guide/network) as a client, routes with address translation (IPv4) and hands the PC an address by DHCP unless that is turned off. Nothing on the dongle listens on the Wi-Fi side.

### USB identities

| USB identity | When |
|---|---|
| `303a:4007` | As usual: serial port, keyboard, mouse, drive |
| `303a:4008` | An image is in, the rescue system or another one: only drive and keyboard, which every BIOS understands. The drive is a USB stick or a DVD drive |
| `303a:4009` | Network for the PC: network card (CDC-NCM), keyboard, mouse, drive. No serial port; the agent connects over the card |
| `303a:1001` | Flashing mode, made by the chip itself |

## Agent

One program without dependencies, in Rust. It finds the dongle by its USB identity, opens the serial port and waits for requests. It ends when the dongle is unplugged.

The live view splits the screen into tiles and sends those that have changed. The app confirms each update, so the agent knows how fast the connection is and never sends more than fits.

## App

The surface is written in Flutter. Below it is a library in Rust that talks to the dongle and the agent. It defines the tools that the pages, the assistant and Claude Code use.

## Flash memory

| Offset | Size | Content |
|---|---|---|
| `0x0` | | Bootloader |
| `0x8000` | | Partition table |
| `0x9000` | 24 KB | `nvs`: paired devices and the rescue mode |
| `0x10000` | 1500 KB | Firmware |
| `0x190000` | 4 KB | `board`: [board settings](/hardware/custom) as JSON, and the request to open the SD card |

The flasher does not write to `nvs`, so an update keeps the paired devices.

## The SD card over USB

The flashing mode of the chip cannot reach the SD card, so the running firmware does it, on the serial port that the agent uses. The flasher sends the line `rdbg-card` first, which no frame of the agent begins with. After that come requests as JSON with a length in front: `info`, `list`, `hash`, `write`, `remove`, `format` and `finish`. The flasher asks for the checksum of each file and sends those that differ. The dongle writes a file under a temporary name, compares the checksum and only then replaces the old one. `finish` ends it, and the PC sees the drive again. There is no card service in the network mode, which has no serial port.

The card is locked when the dongle starts, so that a program on a PC cannot change it on its own. Only `info` and `finish` work then, and the display asks for the button. One short press unlocks the card until the dongle loses power. The other way is a request that the flasher writes behind the board settings in flashing mode, which also needs the button. The firmware deletes that request when it starts, and the card is unlocked for that one run.

While the card is open, the PC does not see the drive of the dongle. A card that a PC has started from is not opened.

## Releases

`firmware.json` lists the parts of the firmware with their offsets, sizes and SHA-256 checksums, and `card.json` the files of the SD card with their paths, sizes and checksums. The flasher checks the firmware before it writes, and the dongle checks the files of the card. This website holds a copy of the latest release, because browsers may not load the files from the release itself.
