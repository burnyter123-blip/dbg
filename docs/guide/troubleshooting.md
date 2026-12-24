# Troubleshooting

## Flashing

### The board is not in the list of ports

- Put it into flashing mode: unplug it, hold BOOT, plug it in, then release BOOT. If it has a RESET button, you can also hold BOOT, press RESET and release BOOT.
- Try another cable. Some only carry power.
- If the board has two USB sockets, use the one that belongs to the chip, usually labelled USB and not UART.
- Choose “Show all ports”.

### “The port is in use”

Another program has the port open, such as a serial monitor or another tab. On Linux, your user also needs access to it. On Debian and Ubuntu this is the group `dialout`, on Arch `uucp`:

```sh
sudo usermod -aG dialout $USER
```

Sign out and in again afterwards.

### The connection was lost while writing

Bring the board into flashing mode again and repeat. The flashing mode is in the chip and cannot be overwritten.

### “rdbg card setup” is not in the list

Unplug the board and plug it in again without holding the button, then click “Continue” once more. The board waits for the files until it is unplugged. If its display shows the name of the dongle instead, it is no longer waiting: bring it into flashing mode and choose “Only the SD card”.

### The page finds no card

Many boards have a slot that you can reach while they are plugged in. Put the card in and click “Look again”. On the LILYGO T-Dongle-S3 the slot is inside the plug: unplug it, put the card in, bring it into flashing mode and choose “Only the SD card”.

### Filling the card stops

Click “Try again”. Files that are already complete are skipped. If it stops again, erase the card with the button there, or use another card.

### The display stays dark

The [board settings](/hardware/custom#when-the-display-is-wrong) are probably wrong. Correct them in the flasher and write only the settings.

If the settings cannot be used at all, the dongle starts without display, LED and SD card. USB and Bluetooth still work.

## Connecting

### The app does not find the dongle

- Turn on Bluetooth. Android may also ask for the permission to find devices nearby.
- Disconnect other phones. The dongle talks to one app at a time.

### Pairing is refused

Press the button on the dongle briefly and try again within 60 seconds. The display must show “Pair:”.

If you have made the dongle forget its devices, also remove it from the list in the app with “Unpair”.

## The display of the dongle

| It shows | What to do |
|---|---|
| “Drive: no SD card” | The card is missing or cannot be read. Unplug the dongle, put the card in and plug it in again. |
| “SD label not RDBG” | Choose “Only the SD card” in the [flasher](/flash). It also corrects the name. |
| “Boot: rescue” | The rescue mode is on. End it in the app. |
| “Agent: none” | The agent is not running on the PC. |

| LED | Meaning |
|---|---|
| Red | Keys or the mouse are being used |
| Orange | Pairing is allowed or in progress |
| Green | App and agent are connected |
| Blue | Only the app is connected |
| Cyan | Only the agent is connected |
| Dim white | Nothing is connected |

## Starting the agent

### Wrong characters are typed

The keyboard layout in the app differs from the one on the PC. Choose the layout that the PC uses. German and US are available.

### The dongle refuses to type

Caps Lock is on at the PC, or the SD card is missing. The keyboard layouts are on the card.

### Windows says it cannot find the drive

Wait until the drive `RDBG` appears in the Explorer and start again. Some companies block USB drives. Ask the administrator there and do not work around it.

### Nothing happens on Linux

The start command uses Alt+F2, which GNOME, KDE and Cinnamon have. Also check that the drive is mounted. You can start the agent by hand in a terminal, from the directory of the drive:

```sh
sh rdbg.sh
```

## In a session

### The screen is hidden

Windows shows the question for administrator rights or the lock screen. Programs cannot see either. The person at the PC has to answer.

### Files are slow

Bluetooth carries some tens of kilobytes a second. For larger files, use a USB stick or let the PC download them.

## Rescue system

### The PC starts its own system

Press the key for the boot menu earlier, or choose the USB drive in the BIOS. Some PCs only start from USB after this has been allowed in the BIOS.
