# The app

The app runs on Android 8 or newer and on Linux with BlueZ. It is the same app on both. A wide window shows the assistant next to the page you are on.

<Screenshot name="desktop" alt="The app on Linux with a terminal on the PC and the chat with the assistant next to it" />

## Screen

Shows the screen of the PC. You can click, scroll and type in it. The clicks and keys come from the dongle, so they also work in windows with administrator rights.

The live view uses most of the Bluetooth link. It starts with a button and stops when you leave the page. When much of the picture changes, it first gets coarse and then sharp again. We measured 7 to 9 pictures a second at a rate of 100 kbit/s.

Some things cannot be seen:

- **Windows** hides the question for administrator rights and the lock screen from all programs. The person at the PC answers them.
- **Linux with Wayland** asks the person at the PC first which screen may be shared. If the agent runs as root, it sees all screens without that question.

## Terminal

“Open shell” keeps one shell open, as if you were sitting at the PC. “Single commands” runs one command after the other and shows how each one ended. You can choose the shell, such as PowerShell or cmd on Windows and bash or sh on Linux.

## Files

View and edit text files, create folders, move and delete, upload and download. After a transfer, both sides compare the checksum of the file.

<Screenshot name="phone-files" alt="The files of the PC in the app on a phone" is-phone />

## Keyboard and mouse

This page works without the agent, because the dongle is a real USB keyboard and mouse to the PC. Use it in the BIOS, at the login screen, or when the PC has no working keyboard.

- Choose the keyboard layout that is set on the PC.
- Text is refused while Caps Lock is on at the PC.
- On Linux, the right Ctrl key stops sending your keys to the PC.

## Actions

Prepared repairs with questions. See [Actions](/guide/actions).

## Activity

Lists what has been done on the PC, by you, by the assistant and by Claude Code. Live keyboard and mouse input is not in this list.

## Dongle

Shows the version of the firmware, the state of the SD card and which drive the PC sees. Here you turn on the [rescue system](/guide/rescue) and the [network for the PC](/guide/network), and disconnect.

## Firmware over USB

On Linux and Android the app can write the firmware to a dongle over the cable and manage its SD card. Open “Firmware over USB” in the menu.

1. Hold the button of the dongle (BOOT on most boards).
2. Plug it into the phone or the computer while you hold the button, then let go.
3. The page shows the board, the firmware on it and the newest release. Tap “Write firmware”.

The page tells you when the dongle is plugged in the usual way, and shows how to start it in flashing mode. The pairing, the saved Wi-Fi networks and the settings of the board stay. The app loads the firmware from the newest release, so it needs internet for that.

A board that was never set up asks which board it is. Choose it from the list, and the firmware is written with the pins of that board. A board that is not in the list, or one you wired yourself, is set up on the [website](/flash).

On Linux your user needs access to serial ports, usually through the group `dialout` or `uucp`. On Android, the system asks whether rdbg may use the dongle.

### The SD card

In flashing mode, tap “Files and images on the SD card”. The dongle restarts into its mode for the card, and the page shows the size and the free room of the card.

- **Compare and update** compares the files of rdbg on the card with the newest release and writes only those that differ: the agents, the launchers, the keyboard layouts and the rescue system.
- **Images the PC can start from** lists the images on the card. “Add an image” copies a raw disk image (`.img`) of up to 4 GB from the phone or the computer to the card; the bin removes one. The dongle writes about 1 MB per second, so a large image takes a while. An `.iso` file can be kept on the card, but a PC cannot start from it yet.
- **Format the card** erases everything on it.
- **Done** restarts the dongle into its usual mode.
