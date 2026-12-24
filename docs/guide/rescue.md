# Rescue system

If the PC does not start any more, it can start a small Debian Linux from the dongle. The agent runs in it with all rights, so you can use the terminal, the files and Claude as usual.

It is loaded into memory. It only reads the disks of the PC until you decide otherwise.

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

## On the screen of the PC

The rescue system checks the PC by itself and shows its health as a number from 0 to 100, with the most important problem beside it, for example “Disk 2 is failing”. Choose a line to see more. You can use the keyboard (arrows, Enter, Esc, Tab) or a mouse. The line at the bottom shows what is done through the dongle, and “Activity” shows all of it.

### Health of the PC

Each part of the ring is an area: disks, memory, heat, battery, disk speed, network, start and messages of the hardware. The number is 100 less the points of each area, and an area costs as much as its worst problem.

| Problem | Points |
|---|---|
| A disk says that it is failing, or the memory has errors | 80 |
| No disk was found | 60 |
| A disk has lost data, or its reserve is used up | 50 |
| A disk has bad places, or the processor is at its heat limit | 25 |
| An SSD is worn out by 90% or more, or the processor reports errors | 20 |
| Something is very hot, or the battery holds less than half | 15 |
| A disk is far too slow, no system is in the start list, or the hardware reports problems with a disk, a cable or heat | 10 |
| The battery holds less than 80%, the network does not work, or a disk cable has errors | 5 |

From 90 the number is green, up to 50 it is red. What was not checked is grey and does not count, neither as good nor as bad. Disk speed and memory are only tested when you start them, so they are grey at first. The points are our own weighting and not a forecast of when something breaks.

### What it checks

- **This PC and Hardware:** model, serial number, processor, memory modules, mainboard and BIOS, battery, graphics, network cards and USB devices. The model of a screen cannot be read.
- **Disk health:** condition, heat, wear, reserve and age of each disk, and what they mean. “All values of the disk” shows the values the disk itself reports. Many USB disks do not report any.
- **Disks:** a map of each disk with its partitions and how full they are.
- **Network:** the way from the cable to the internet, and where it is broken.
- **Disk speed and Memory:** short tests. The full memory test is in the start menu of the dongle.
- **Start entries and Messages:** what the PC starts in which order, and what its hardware complained about.

### Tools

**Rescue files** copies folders of the PC to a USB disk or a network share. The disk of the PC is only read. Files that cannot be read are left out and listed. The files go into a new folder called “Rescued files”.

**Windows crashes** shows the last crashes, sudden shutdowns and hardware errors of Windows, and what they usually mean.

**Repair Linux** installs the boot loader of a Linux again if the PC does not start it any more. It works with Debian, Ubuntu, Fedora, Arch, openSUSE and systems made from them, if they use GRUB. It first shows what it will do and asks you. It is the only one of these tools that writes to the disk of the PC. If the disk is failing, copy the files first. With UEFI, Fedora may need a network cable.

Encrypted volumes are shown as locked. Their files cannot be read here.

Alt+F2 opens the checks as a text menu, Alt+F3 a command line, and Alt+F1 goes back.

## In the app

The app has the same tools while the PC runs the rescue system. The first page shows the health of the PC with the same ring and lists the checks. Rescue files, Windows crashes and Repair Linux are under “Rescue”: on Linux in the list on the left, on Android on the first page.

You can start something in the app and watch it on the PC, or the other way round. A copy goes on when the app loses the connection, and the app shows it again when it is back.

Two things work differently in the app:

- If a network share needs a password, start the copy on the screen of the PC. The app does not send passwords.
- There is no “Screen”, because the rescue system has no desktop for it.

If the app says that the rescue system is older than the app, [update the SD card with the flasher](/guide/getting-started#update).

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
- **Repair Linux does not handle LVM, RAID or encrypted systems.** It then changes nothing and says so.

::: warning BitLocker
If you change something about Secure Boot, Windows can ask for the recovery key of BitLocker at its next start. Have the key ready before you change it.
:::

## Your own tools

Programs in the directory `tools` of the SD card are available in the rescue system. The dongle can also show other images to the PC: put a raw image that is smaller than 4 GiB into `images` as `NAME.img`. Its name may have up to 32 letters, digits, `-` and `_`. The PC can only read the drive, so systems that write to it, such as Tails, do not run.

## End it

Restart the PC or switch it off. The rescue mode ends by itself once the system is in memory, so the PC then starts from its own disk again. If you have not used it, choose “End rescue mode” in the app.
