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

### “rdbg service dongle” is not in the list

Unplug the board and plug it in again without holding the button, then click “Continue” once more. The port is there while the display shows the name of the dongle. It is missing while the dongle shares the [network of the phone](/guide/network) with the PC: end that in the app first.

### The page asks for the button of the dongle

The dongle only lets a page or the app change its SD card after somebody has pressed its button once. The display says “SD card” and asks for it. One short press is enough, and it holds until the dongle is unplugged. Right after the firmware was written together with the card, the dongle does not ask.

While the card is open like this, the PC does not see the drive of the dongle. It comes back when the page is done.

### “The PC uses an image from the SD card”

The PC was started from the rescue system or another image on the card, so the card cannot be changed now. End that in the app first.

### The page finds no card

Many boards have a slot that you can reach while they are plugged in. Put the card in and click “Look again”. On the LILYGO T-Dongle-S3 the slot is inside the plug: unplug it, put the card in, plug it in again and click “Start again after unplugging”. The page then asks for the button of the dongle.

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

Press the button on the dongle briefly and try again within 60 seconds. The display must show “Pairing”.

If the dongle has forgotten its devices, every phone and computer that was paired before must forget it too. This is so after you have held its button for 10 seconds, and after “Erase the board first” in the flasher. In the list of the app, open the menu of the dongle, choose “Unpair” and pair again.

## The display of the dongle

| It shows | What to do |
|---|---|
| “No SD card” | The card is missing or cannot be read. Unplug the dongle, put the card in and plug it in again. |
| “SD card has no agents” | The directory `drive` of the card is empty or missing. Plug the dongle into your computer and choose “Fill only the SD card” in the [flasher](/flash). |
| “PC can start from rescue” | The rescue mode is on. End it in the app. |
| “No agent on the PC” | The agent is not running on the PC. |

The four signs at the bottom stand for the app (Bluetooth), the agent on the PC, the SD card and the Wi-Fi for the PC. A white sign is in use, a grey one is not, and a yellow one needs attention.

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

The keyboard layout in the app differs from the one on the PC. Choose the layout that the PC uses. If only German and US are offered, update the firmware and the SD card files of the dongle.

These layouts are available: Belgian, Brazilian (ABNT2), Czech, Danish, French, German, Hungarian, Italian, Latin American, Norwegian, Polish (Programmers), Portuguese, Spanish, Swedish and Finnish, Swiss French, Swiss German, Turkish (Q), UK, US and US International. For any other, add one of them on the PC and switch to it while you work.

### The dongle refuses to type

Caps Lock is on at the PC, or the SD card is missing. The keyboard layouts are on the card.

### Windows says it cannot find the drive

Wait until the drive `RDBG` appears in the Explorer and start again. Some companies block USB drives. Ask the administrator there and do not work around it.

You can also start the agent by hand: open the drive `RDBG` in the Explorer and open `rdbg.cmd`. It starts the agent for the processor of the PC.

### Nothing happens on Linux

- Check the system and the desktop in the app. [Each desktop](/guide/systems#how-each-desktop-starts) has its own keys, and somebody may have changed them on the PC.
- The desktop must be unlocked and in front. Click on its background and start again.
- Small systems can lack `udisks2`, which opens the drive.

Two ways work without these keys:

- Choose “Bare Linux” in the app and [sign in on a text console](/guide/bare-linux).
- Open the drive `RDBG` in the file manager of the PC, open a terminal in it and run:

```sh
sh rdbg.sh
```

Add `--admin` to start it with administrator rights.

### The PC does not allow programs to run from the drive

The agent then does not start, and nothing is copied to the PC. Some companies set this up on purpose. Ask the administrator there.

### There is no agent for this kind of PC

The dongle has no agent for the processor of the PC. [Supported systems](/guide/systems) lists the ones it has. Keyboard and mouse still work.

### Another program has the port of the dongle open

The agent needs the serial port of the dongle for itself. On Linux, a program that opens every serial port it finds can take it first. The agent names that program and waits a few seconds. If the program keeps the port, the agent asks it to end and says so. Start that program again when you are done; if it comes back by itself and takes the port again, stop it by hand.

## In a session

### The screen is hidden

Windows shows the question for administrator rights or the lock screen. Programs cannot see either. The person at the PC has to answer.

### Files are slow

Bluetooth carries some tens of kilobytes a second. For larger files, use a USB stick or let the PC download them.

## Rescue system

### The PC starts its own system

Press the key for the boot menu earlier, or choose the DVD drive on USB in the BIOS. Some PCs only start from USB after this has been allowed in the BIOS.
