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

It does two separate things.

**It passes data on.** Bytes go from the USB serial port to Bluetooth and back. The dongle does not understand them, because the app and the agent encrypt them.

**It is a keyboard, a mouse and a drive.** The app sends it commands for this on a second Bluetooth channel, as JSON. The dongle types text with the keyboard layouts on the SD card. All of them are in the text file `layouts/keyboards.pack`, and the dongle only loads the one in use. The drive is not the SD card. The firmware makes up a read-only FAT16 volume named `RDBG` whose only content is the files in the directory `drive` of the card, and reads their content from the card when the PC asks for it. The PC never reads a block of the card itself. In rescue mode the drive is a DVD drive with `images/rescue.iso`; after the rescue system has started, it is made up from the directory `tools` until a PC sets the dongle up again.

**It can be a network card.** The chip has four endpoints towards the PC besides the control endpoint, and serial port, keyboard and drive use all of them. A network card needs two, so it replaces the serial port while it is on. The agent then connects to TCP port 4007 of the dongle over that card instead; the dongle accepts this on the card only, never from the Wi-Fi, and passes the bytes on like those of the serial port. The dongle joins a Wi-Fi as a client and routes between the two with address translation (IPv4). It hands the PC an address by DHCP unless that is turned off. Nothing on the dongle listens on the Wi-Fi side, and the app keeps talking to it over Bluetooth only: the Wi-Fi name and password travel over the paired Bluetooth connection and stay in the flash of the dongle.

**It can be a DVD drive.** With an image in, the drive of the dongle shows a file from `images` on the SD card instead of the agents. As a USB stick it has blocks of 512 bytes, as before. As a DVD drive it reports itself as a CD/DVD device with blocks of 2048 bytes and answers the few extra questions such a drive gets: the table of contents with one data track, the configuration (CD or DVD by size), the media event and the capabilities. Without `as`, an `.iso` whose first sector has a partition table goes in as a stick, any other `.iso` as a DVD. FAT32 holds no file of 4 GB, so an image may continue in `NAME.iso.1`, `NAME.iso.2` and so on; all pieces but the last have the same size, and the dongle reads across them. What is in, and as what, is kept in the flash of the dongle until it is taken out or the PC ejects it.

There is little logic on the dongle on purpose. Many boards have no memory besides the 512 KB in the chip, so it sends data on at once and collects nothing.

| USB identity | When |
|---|---|
| `303a:4007` | As usual: serial port, keyboard, mouse, drive |
| `303a:4008` | An image is in, the rescue system or another one: only drive and keyboard, which every BIOS understands. The drive is a USB stick or a DVD drive |
| `303a:4009` | Network for the PC: network card (CDC-NCM), keyboard, mouse, drive. No serial port; the agent connects over the card |
| `303a:1001` | Flashing mode, made by the chip itself |

## Agent

One program without dependencies, in Rust. It finds the dongle by its USB identity, opens the serial port and waits for requests: run a command, open a shell, read a file, send the screen. It ends when the dongle is unplugged.

The live view splits the screen into tiles and sends those that have changed. The app confirms each update. This tells the agent how fast the connection is, so it never sends more than fits and commands do not have to wait.

## App

The surface is written in Flutter. Below it is a library in Rust that talks to the dongle and the agent, and defines the tools. The pages of the app, the assistant in the app and Claude Code all use the same tools.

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

The flashing mode of the chip cannot reach the SD card, so the running firmware does it, on the same serial port that the agent uses. The flasher sends the line `rdbg-card` first. A frame of the agent can never begin like that, so the firmware knows who is there. After that come requests as JSON with a length in front: `info`, `list`, `hash`, `write`, `remove`, `format` and `finish`. The flasher asks for the checksum of each file and sends those that differ. The dongle writes a file under a temporary name, compares the checksum and only then replaces the old one. `finish` ends it, and the PC sees the drive again. There is no card service in the network mode, which has no serial port.

The card is locked when the dongle starts. Then only `info` and `finish` work, and `info` says that it is locked. Everything else is refused, and the display asks for the button. One short press unlocks the card until the dongle loses power. So a program on a PC cannot change the card on its own: somebody has to stand at the dongle. The other way is a request that the flasher writes behind the board settings in flashing mode, which also needs the button. The firmware deletes that request when it starts, and the card is unlocked for that one run.

While the card is open, the PC does not see the drive of the dongle. A card that a PC has started from is not opened.

## Releases

A release has the parts of the firmware with `firmware.json`, which lists their offsets, sizes and SHA-256 checksums. It also has the files of the SD card with `card.json`, which lists their paths, sizes and checksums. This website holds a copy of the files of the latest release, because browsers may not load them from the release itself. The flasher compares size and checksum of the firmware before it writes. For the files of the card, the dongle does that.
