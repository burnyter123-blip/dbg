# Rescue system

If the PC does not start any more, it can start a small Debian Linux from the dongle. The agent runs in it with all rights, so you can use the terminal, the files and Claude as usual.

It works on PCs with UEFI, also with Secure Boot, and on older ones with a BIOS. It is loaded into memory and does not touch the disks of the PC. If you want to change something on a disk, you mount it yourself.

It is on the SD card if “With the rescue system” was ticked when the card was filled. If not, [add it with the flasher](/guide/getting-started#update).

## Start it

1. Choose “Rescue mode” in the app and turn it on. The dongle is now a USB drive and a keyboard. A running agent ends.
2. Restart the PC and press the key for its boot menu. The app has buttons for these keys.
3. Choose the USB drive. It is called “rdbg service drive”.
4. Wait. About 115 MB are loaded, which takes about two minutes. A USB hub can make it slower.
5. The agent connects by itself.

| Maker | Key for the boot menu |
|---|---|
| Dell, Lenovo, Acer | F12 |
| HP | F9 or Esc |
| Asus | F8 or Esc |
| MSI | F11 |

Press Esc while it loads to see its messages. The dongle stays in this mode when the PC cuts its power during the restart.

## Use it at the PC

**Alt+F2** opens a menu on the PC. Its tools only read:

| Tool | Command |
|---|---|
| This PC | `rescue pc` |
| Disk health | `rescue health` |
| Disks | `rescue disks` |
| Network | `rescue network` |
| Disk speed | `rescue speed` |
| Memory | `rescue memory` |
| Start entries | `rescue starts` |
| Messages | `rescue messages` |

You can also run the commands in the terminal of the app. `rescue report` writes everything together. **Alt+F1** shows what is being done through the dongle.

## Your own tools

Programs in the directory `tools` of the SD card are available in the rescue system. The dongle can also show other images to the PC: put a raw image that is smaller than 4 GiB into `images` as `NAME.img`. Its name may have up to 32 letters, digits, `-` and `_`. The PC can only read the drive, so systems that write to it, such as Tails, do not run.

## End it

Restart the PC or switch it off. The rescue mode ends by itself once the system is in memory, so the PC then starts from its own disk again. If you have not used it, choose “End rescue mode” in the app.
