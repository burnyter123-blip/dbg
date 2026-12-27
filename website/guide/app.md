# The app

[Getting started](/guide/getting-started#get-the-app) lists the systems it runs on. A wide window shows the assistant next to the page you are on.

<Screenshot name="desktop" alt="The app on Linux with a terminal on the PC and the chat with the assistant next to it" />

## Screen

Shows the screen of the PC. You can click, scroll and type in it. The clicks and keys come from the dongle, so they also work in windows with administrator rights.

The live view uses most of the Bluetooth link, so it stops when you leave the page. We measured 7 to 9 pictures a second at 100 kbit/s. When much of the picture changes, it is coarse at first.

Windows hides the question for administrator rights and the lock screen from all programs. The person at the PC answers them. Linux with Wayland first asks the person at the PC which screen may be shared, unless the agent runs as root.

## Terminal

“Open shell” is a full terminal on the PC, in which programs such as htop and vim work. On a phone, a row above the keyboard has Esc, Tab, Ctrl, Alt and the arrow keys. Copy with Ctrl+Shift+C and paste with Ctrl+Shift+V. If there are no colours, the agent on the SD card is older than 0.3.11: [update the card](/guide/getting-started#update).

“Single commands” runs one command after the other and shows how each one ended.

You can choose the shell, such as PowerShell or cmd on Windows and bash or sh on Linux.

## Files

View and edit text files, create folders, move and delete, upload and download. Transfers are checked with a checksum.

<Screenshot name="phone-files" alt="The files of the PC in the app on a phone" is-phone />

## Keyboard and mouse

This page works without the agent, also in the BIOS and at the login screen. Choose the keyboard layout that is set on the PC. On a phone it is behind the button at the top right.

- Move a finger over the pad to move the pointer. A tap is a click, a tap with two fingers a right click. To drag something, hold until it is picked up, then move.
- Scroll with two fingers, or on the strip at the edge of the pad.
- For a combination, tap Ctrl, Shift, Alt, AltGr or Win, then a key or one letter in the text box. The letter is sent at once.
- Text is refused while Caps Lock is on at the PC.
- On Linux, the right Ctrl key stops sending your keys to the PC.

## Activity

Lists what you, the assistant and Claude Code have done on the PC. Live keyboard and mouse input is not in this list.

## Dongle

Shows the version of the firmware, the state of the SD card and which drive the PC sees. Here you turn on the [rescue system](/guide/rescue) and the [network for the PC](/guide/network), and disconnect.

## Firmware over USB

On Linux and Android the app can write the newest firmware to a dongle over the cable. It needs internet for that.

1. Open “Firmware over USB” in the menu.
2. Hold the button of the dongle (BOOT on most boards).
3. Plug it into the phone or the computer while you hold the button, then let go.
4. The page shows the board, the firmware on it and the newest release. Tap “Write firmware”.

Afterwards the dongle restarts, and the app updates the files on its SD card. The pairing, the saved Wi-Fi networks and the settings of the board stay.

For a board that was never set up, choose it from the list. If it is not there, set it up on the [website](/flash).

On Linux your user needs [access to serial ports](/guide/troubleshooting#the-port-is-in-use). Android asks whether rdbg may use the dongle.

### The SD card

Plug the dongle in without holding its button and open “SD card” on the same page. Press the button on the dongle once when you are asked. The card can then be changed until the dongle is unplugged. While it is open, the PC does not see the drive of the dongle.

- “Compare and update” writes the files of rdbg that differ from the newest release.
- “Add an image” copies an image that a [PC can start from](/guide/images) to the card. The bin removes one.
- “Format the card” erases everything on it.
