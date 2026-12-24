# Rescue system

If the PC does not start any more, it can start a small Debian Linux from the dongle. The agent runs in it with all rights, so you can use the terminal, the files and Claude as usual.

It is loaded into memory and does not touch the disks of the PC until you work on them.

It is on the SD card if “With the rescue system” was ticked when the card was filled. If not, [add it with the flasher](/guide/getting-started#update).

## Start it

1. Choose “Rescue mode” in the app and turn it on. The dongle is now a USB drive and a keyboard. A running agent ends.
2. Restart the PC and press the key for its boot menu. The app has buttons for these keys.
3. Choose the USB drive. It is called “rdbg service drive”.
4. Wait. Loading takes about two minutes. A USB hub can make it slower.
5. The agent connects by itself.

| Maker | Key for the boot menu |
|---|---|
| Dell, Lenovo, Acer | F12 |
| HP | F9 or Esc |
| Asus | F8 or Esc |
| MSI | F11 |

The dongle stays in this mode when the PC cuts its power during the restart.

## Which PCs it starts on

We have tested the start in virtual machines:

- with UEFI
- with UEFI and Secure Boot, with the signatures of Microsoft from 2011 and from 2023
- with a legacy BIOS
- with MBR and with GPT disks

It has these limits:

- **It needs a 64-bit processor from Intel or AMD.** It does not start on PCs with ARM, on Macs with Apple chips, with 32-bit processors or with a 32-bit UEFI.
- **Some PCs only trust Microsoft.** If Secure Boot is set to “Microsoft only”, allow “Microsoft 3rd Party UEFI CA” in the BIOS.
- **There is no Wi-Fi.** Use a network cable if you need the network.
- **The memory test needs Secure Boot to be off.**

::: warning BitLocker
If you change something about Secure Boot, Windows can ask for the recovery key of BitLocker at its next start. Have the key ready before you change it.
:::

## Your own tools

Programs in the directory `tools` of the SD card are available in the rescue system. The dongle can also show other images to the PC: put a raw image that is smaller than 4 GiB into `images` as `NAME.img`. Its name may have up to 32 letters, digits, `-` and `_`. The PC can only read the drive, so systems that write to it, such as Tails, do not run.

## End it

Restart the PC or switch it off. The rescue mode ends by itself once the system is in memory, so the PC then starts from its own disk again. If you have not used it, choose “End rescue mode” in the app.
