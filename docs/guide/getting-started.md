# Getting started

You need:

- a [board with an ESP32-S3](/hardware/)
- a microSD card. 1 GB is enough.
- a phone with Android 8 or newer, or a Linux computer with Bluetooth
- a computer with Chrome or Edge to write the firmware

## Flash the dongle

The website writes the firmware and then fills the microSD card, which stays in the board. The card carries the agent, the keyboard layouts and the rescue system.

1. Put the microSD card into the board while it is unplugged.
2. Open [Flash your device](/flash) in Chrome or Edge.
3. Choose your board. If it is not in the list, enter its pins.
4. Hold BOOT on the board while you plug it into your computer. This starts its flashing mode.
5. Click “Connect”, choose the port, check what will be written and confirm.
6. The board restarts to take the files for the card. The browser sees it as another device then, so it asks for the port a second time. Choose “rdbg card setup”.
7. Leave the board plugged in until the page says that the dongle is ready.

The display now shows the name of the dongle, such as `rdbg-1234`.

### What happens to the card

Your own files stay on it, unless you tick “Erase the card first”. If the board cannot read the card, the page asks before it erases it. This is often so with new cards of more than 32 GB. The card gets the name `RDBG`, which the start commands look for.

The rescue system is by far the largest file. Without it, there is little to send. You can add it later.

### Update

Do the same again. Paired devices stay, and files on the card that have not changed are skipped. To renew only the card, choose “Only the SD card” before you confirm.

## Get the app

There is no finished download of the app yet. [Build from source](/development/building#app) explains how to make it for Android and Linux.

## Pair

1. Plug the dongle into the PC that you want to work on.
2. Open the app. It lists the dongles nearby. Choose the one whose name is on the display.
3. Accept the pairing if your phone asks.

The first phone or computer can pair at any time. For each further one, press the button on the dongle briefly. It then accepts a new device for 60 seconds, and the display shows “Pair:” before the name.

## Start the first session

The PC must be unlocked, and somebody should be sitting at it.

1. In the app, open the page to start the agent. Choose Windows or Linux and the **keyboard layout of the PC**, German or US. With the wrong layout, the dongle types wrong characters.
2. Choose “Start as administrator” or “Start”. The dongle types a short command into the Run window of the PC. You can watch it do so.
3. If Windows asks for administrator rights, the person at the PC answers.
4. The window of the agent opens on the PC, and the app shows the name of the PC.

Now open the terminal, the files or the screen.

On Linux this works with GNOME, KDE and Cinnamon, if the desktop mounts the drive by itself. You may be asked for a password, because Linux does not let everybody use the port of the dongle.

## End the session

Close the window of the agent, choose “Disconnect” in the app, or unplug the dongle. When the agent ends, it also ends the programs it has started.
