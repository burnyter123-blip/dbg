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

“Open shell” is a full terminal on the PC: you type straight into it, and programs that draw the whole window, such as htop, vim or a text installer, work as on the PC itself. On a phone, a row above the keyboard has Esc, Tab, Ctrl, Alt and the arrow keys. Copy with Ctrl+Shift+C and paste with Ctrl+Shift+V. The agent on the SD card has to be version 0.3.11 or newer for this; with an older one the shell still opens, but without colours and full-window programs. “Single commands” runs one command after the other and shows how each one ended. You can choose the shell, such as PowerShell or cmd on Windows and bash or sh on Linux.

## Files

View and edit text files, create folders, move and delete, upload and download. After a transfer, both sides compare the checksum of the file.

<Screenshot name="phone-files" alt="The files of the PC in the app on a phone" is-phone />

## Keyboard and mouse

This page works without the agent, because the dongle is a real USB keyboard and mouse to the PC. Use it in the BIOS, at the login screen, or when the PC has no working keyboard.

- **Pointer:** move a finger over the pad. A tap is a click, a tap with two fingers a right click. To drag something, hold until it is picked up, then move.
- **Scrolling:** use two fingers, or the strip at the edge of the pad.
- **Keys:** they are in four groups under the pad. Shortcuts are named after what they do on Windows. Arrows, Space and Backspace repeat while you hold them.
- **Combinations:** tap Ctrl, Shift, Alt, AltGr or Win, then a key or one letter in the text box. The letter is sent at once.
- Choose the keyboard layout that is set on the PC. On a phone it is behind the button at the top right.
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

The page tells you when the dongle is plugged in the usual way, and shows how to start it in flashing mode. The pairing, the saved Wi-Fi networks and the settings of the board stay. After the firmware, the dongle restarts and the app updates the files on its SD card in the same go. The app loads the firmware from the newest release, so it needs internet for that.

A board that was never set up asks which board it is. Choose it from the list, and the firmware is written with the pins of that board. A board that is not in the list, or one you wired yourself, is set up on the [website](/flash).

On Linux your user needs access to serial ports, usually through the group `dialout` or `uucp`. On Android, the system asks whether rdbg may use the dongle.

### The SD card

The SD card needs no flashing mode. Plug the dongle in the usual way and open “SD card” on the same page. The app asks you to press the button on the dongle once, and the display of the dongle asks for it too. That allows changes to the card until the dongle is unplugged. The page then shows the size and the free room of the card. While the card is open, the PC does not see the drive of the dongle.

- **Compare and update** compares the files of rdbg on the card with the newest release and writes only those that differ: the agents, the launchers, the keyboard layouts and the rescue system.
- **Images the PC can start from** lists the images on the card. “Add an image” copies an `.iso` file or a raw disk image (`.img`) from the phone or the computer to the card; the bin removes one. The dongle writes about 1 MB per second, so a large image takes a while. How a PC starts from one is described under [Start the PC from an image](/guide/images).
- **Format the card** erases everything on it.

When you leave the page, the drive comes back. The dongle does not restart.
