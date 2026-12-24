# Architecture

This is a short overview. The whole description, with the protocols, is in <Source path="ARCHITECTURE.md" />.

```
PC                            Dongle                 Phone or Linux computer
┌───────────────┐    USB    ┌──────────┐ Bluetooth ┌───────────────────────┐
│ Agent         │ ◄───────► │ Firmware │ ◄───────► │ App                   │
│ rdbg.exe      │           │ ESP32-S3 │           │ with Claude and tools │
└───────────────┘           └──────────┘           └───────────────────────┘
        ▲                                                      ▲
        └──────────────── encrypted end to end ────────────────┘
```

## Dongle

It does two separate things.

**It passes data on.** Bytes go from the USB serial port to Bluetooth and back. The dongle does not understand them, because the app and the agent encrypt them.

**It is a keyboard, a mouse and a drive.** The app sends it commands for this on a second Bluetooth channel, as JSON. The dongle types text with the keyboard layouts on the SD card. The drive is the SD card itself, read-only.

There is little logic on the dongle on purpose. Many boards have no memory besides the 512 KB in the chip, so it sends data on at once and collects nothing.

| USB identity | When |
|---|---|
| `303a:4007` | As usual: serial port, keyboard, mouse, drive |
| `303a:4008` | Rescue mode: only drive and keyboard, which every BIOS understands |
| `303a:4012` | Card setup: only a serial port that takes the files for the SD card |
| `303a:1001` | Flashing mode, made by the chip itself |

## Agent

One program without dependencies, in Rust. It finds the dongle by its USB identity, opens the serial port and waits for requests: run a command, open a shell, read a file, send the screen. It ends when the dongle is unplugged.

The live view splits the screen into tiles and sends those that have changed. The app confirms each update. This tells the agent how fast the connection is, so it never sends more than fits and commands do not have to wait.

## App

The surface is written in Flutter. Below it is a library in Rust that talks to the dongle and the agent, and defines the tools. The pages of the app, Claude in the app and Claude Code all use the same tools.

## Flash memory

| Offset | Size | Content |
|---|---|---|
| `0x0` | | Bootloader |
| `0x8000` | | Partition table |
| `0x9000` | 24 KB | `nvs`: paired devices and the rescue mode |
| `0x10000` | 1500 KB | Firmware |
| `0x190000` | 4 KB | `board`: [board settings](/hardware/custom) as JSON, and the request for card setup |

The flasher does not write to `nvs`, so an update keeps the paired devices.

## Card setup

The flashing mode of the chip cannot reach the SD card, so the firmware does it. The flasher writes a request behind the board settings and restarts the board. The firmware deletes the request at once and starts as a plain serial port, without Bluetooth, keyboard and drive. The page asks for the checksum of each file and sends those that differ. The dongle writes a file under a temporary name, compares the checksum and only then replaces the old one. At the end it restarts as usual.

Only somebody who can put the board into flashing mode can start this. The request works once.

## Releases

A release has the parts of the firmware with `firmware.json`, which lists their offsets, sizes and SHA-256 checksums. It also has the files of the SD card with `card.json`, which lists their paths, sizes and checksums. When this website is built, it copies the files of the latest release, because browsers may not load them from the release itself. The flasher compares size and checksum of the firmware before it writes. For the files of the card, the dongle does that.
