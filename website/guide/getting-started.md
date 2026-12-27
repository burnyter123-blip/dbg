# Getting started

You need:

- a [board with an ESP32-S3](/hardware/)
- a microSD card. 1 GB is enough.
- a phone with Android 8 or newer, or a computer with Linux or Windows and Bluetooth
- a computer with Chrome or Edge to write the firmware

## Flash the dongle

The website writes the firmware and then fills the microSD card, which stays in the board. The card carries the agent, the keyboard layouts and the rescue system.

1. Put the microSD card into the board while it is unplugged.
2. Open [Flash your device](/flash) in Chrome or Edge.
3. Choose your board. If it is not in the list, enter its pins.
4. Hold BOOT on the board while you plug it into your computer. This starts its flashing mode.
5. Click “Connect”, choose the port, check what will be written and confirm.
6. The board restarts as the dongle and takes the files for the card. The browser sees it as another device then, so it asks for the port a second time. Choose “rdbg service dongle”.
7. Leave the board plugged in until the page says that the dongle is ready.

The display now shows the name of the dongle, such as `rdbg-1234`.

### What happens to the card

Your own files stay on it, unless you tick “Erase the card first”. If the board cannot read the card, the page asks before it erases it. This is often so with new cards of more than 32 GB. The PC that you later plug the dongle into does not see these files. It sees a drive named `RDBG` with only the agents, which the dongle makes up from the directory `drive` of the card.

The rescue system is by far the largest file. Without it, there is little to send. You can add it later.

### Update

Do the same again. Paired devices stay, and files on the card that have not changed are skipped. To renew only the card, plug the dongle in as usual, without holding BOOT, and choose “Fill only the SD card” on the first step of the page. The page then asks you to press the button on the dongle once. Its display asks for that too.

## Get the app

The app is part of each <Releases>release</Releases>.

| File | For | How to start |
|---|---|---|
| `rdbg-android.apk` | Android 8 or newer | Open the file on the phone and allow the installation. |
| `rdbg-linux-x64.tar.gz` | Linux from 2024 or newer, such as Ubuntu 24.04 or Debian 13, on a 64-bit Intel or AMD processor | Unpack it and start `rdbg_app`. `add-to-menu.sh` puts it into the menu of your desktop. |
| `rdbg-windows-x64.zip` | Windows 10 or 11, 64-bit | Unpack it and start `rdbg_app.exe`. |
| `rdbg-macos-arm64.zip` | macOS 12 or newer on a Mac with Apple silicon | Unpack it. It is not signed: open it the first time with a right click and “Open”, or allow it under Privacy & Security in the settings. |
| `rdbg-ios-unsigned.ipa` | iPhone with iOS 15 or newer | It is not signed. Sign it with your own Apple account, for example with Xcode or a sideloading tool, and install it. |

The apps for Windows, for the Mac and for the iPhone are new. We could build them, but not yet try them with a dongle. On the Mac and the iPhone there is no “Firmware over USB” and no voice input, and a pairing is removed in the Bluetooth settings of the system.

## Pair

1. Plug the dongle into the PC that you want to work on.
2. Open the app. It lists the dongles nearby. Choose the one whose name is on the display.
3. Accept the pairing if your phone asks.

The first phone or computer can pair at any time. For each further one, press the button on the dongle briefly. It then accepts a new device for 60 seconds, and the display shows “Pairing”.

## Start the first session

Somebody must be signed in at the PC, with the desktop unlocked and in front. That person should stay there.

1. In the app, tap “Choose the system” and pick what the PC runs. You can search for it. If you do not know, “Not sure?” helps by what the PC shows. For some Linux systems the app also asks for the desktop.
2. Choose the **keyboard layout of the PC**. There are 20, and the search finds them by language or country. The dongle remembers the last one. With the wrong one the dongle types wrong characters and still presses Enter.
3. Choose “Start as administrator” or “Start”. The dongle opens the Run window or a terminal on the PC and types a command. You can watch it do so.
4. If the PC asks for administrator rights or a password, the person at the PC answers.
5. The agent opens in a window on the PC, and the app shows the name of the PC.

<Screenshot name="phone-systems" alt="The list of systems in the app, with a search field" is-phone />

Now open the terminal, the files or the screen.

[Supported systems](/guide/systems) lists what you can choose and what was tested. If the PC has no desktop, choose “Bare Linux” and follow [Linux without a desktop](/guide/bare-linux).

On Linux, “Start” can also ask for a password, because Linux does not let everybody use the port of the dongle.

## End the session

Close the window of the agent, choose “Disconnect” in the app, or unplug the dongle. When the agent ends, it also ends the programs it has started.
