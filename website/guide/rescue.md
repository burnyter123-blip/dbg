# Rescue system

If the PC does not start any more, it can start a small Debian Linux from the dongle. The agent runs in it with all rights, so you can use the terminal, the files and the assistant as usual.

The system is loaded into memory. It only reads the disks of the PC until you decide otherwise.

It is on the SD card if “With the rescue system” was ticked when the card was filled. If not, [add it with the flasher](/guide/getting-started#update).

## Start it

1. Choose “Rescue mode” in the app and turn it on. The dongle is now a DVD drive and a keyboard. A running agent ends.
2. Restart the PC and press the key for its boot menu. The app has buttons for these keys.
3. Choose the DVD drive on USB. It is called “rdbg DVD drive”, or “USB CD/DVD” on older PCs.
4. Wait a bit more than a minute. The agent connects by itself.
5. **Keep the dongle plugged in for another minute**, while larger tools and drivers for rare hardware load. After that the PC needs the dongle only for the connection to the app.

| Maker | Key for the boot menu |
|---|---|
| Dell, Lenovo, Acer | F12 |
| HP | F9 or Esc |
| Asus | F8 or Esc |
| MSI | F11 |

To end it, restart the PC or switch it off. It then starts from its own disk again. If you have not used the rescue system, choose “End rescue mode” in the app.

## On the screen of the PC

The rescue system checks the PC by itself and shows its health as a number, with the most important problem beside it. Choose a line to see more, with the keyboard (arrows, Enter, Esc, Tab) or a mouse. The line at the bottom shows what is done through the dongle, and “Activity” shows all of it.

Alt+F2 opens the checks as a text menu, Alt+F3 a command line, and Alt+F1 goes back.

### Health of the PC

The number starts at 100. Each area of the ring (disks, memory, heat, battery, disk speed, network, start and messages of the hardware) takes away the points of its worst problem.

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

From 90 the number is green, up to 50 it is red. What was not checked is grey and does not count. Disk speed and memory are only tested when you start them. The points are our own weighting and not a forecast of when something breaks.

The full memory test is in the start menu of the dongle. Many USB disks do not report their health.

## In the app

The first page of the app shows the same health and checks while the PC runs the rescue system. The tools below are under “Rescue”: on Linux in the list on the left, on Android on the first page.

You can start something in the app and watch it on the PC, or the other way round. A copy or a clone goes on when the app loses the connection. There is no “Screen”, because the rescue system has no desktop.

## Rescue files

Copies folders of the PC to a USB disk or a [network share](#network-shares), into a new folder called “Rescued files”. The disk of the PC is only read. Files that cannot be read are left out and listed.

## Recover lost files

Do not use the disk any more until its files are saved. Whatever is written to it, also by Windows itself, can overwrite what you look for. Start the rescue system, choose “Recover files”, and say what happened:

- **Files were deleted** shows the deleted files of a volume with their names and folders, also those from an emptied recycle bin. Tick what you want, or save all. This works with NTFS, FAT, exFAT and HFS+. Linux file systems do not keep the names of deleted files.
- **A volume is missing** looks for volumes that a disk does not list any more, for example after its partition table was deleted or damaged. You can copy the files of such a volume, or put it back so that the PC lists it again.
- **Nothing else helped** looks for files by their content, also on a formatted or damaged disk. These files have no names and are sorted into folders by kind. A large disk can take many hours. You can stop it, and what was found until then stays.

Files are saved to a USB disk or a [network share](#network-shares), into a new folder called “Recovered files”. The searched disk is only read. The one exception is “Put it back”, which writes to the partition table. It first shows what it will do, and you can undo it until the rescue system ends.

- SSDs usually erase deleted files for good within minutes. A lost volume can still be found.
- A file that is “Partly overwritten” may not open.
- If a disk is failing, [clone it](#clone-a-disk) first and search the clone. Long searches can finish off a failing disk.
- [Unlock encrypted volumes](#unlock-an-encrypted-disk) first.

## Clone a disk

Use this to move a PC to another disk, or to keep a copy of it before a repair. The source is only read.

1. Choose “Clone disk”, then the source: a disk, or an image file.
2. Choose the target. **Everything on it is lost.** The dongle, the source and disks in use are not offered. To make an image, choose a USB disk or a [share](#network-shares), the folder and a name.
3. Read the plan. It shows both disks with their size, serial number and volumes, now and afterwards.
4. Choose “Clone” and confirm the name of the target.

The plan has three options:

- **Use the whole target** is on if the target is larger. The last volume then grows, if it is NTFS, ext4, Btrfs or XFS. A small recovery partition of Windows behind it moves to the end of the disk.
- **Compare afterwards** reads the source and the target once more.
- **Copy every sector** also copies the parts that no file uses. All your files are there without it, and it is faster.

What to know:

- The clone has the same ids as the original. Do not start a PC with both connected.
- A smaller target works if all volumes of the source fit on it. Volumes are not made smaller.
- An image is a raw image (`.img`), as large as the disk. Empty parts take no room if the USB disk or the server can leave them out. A disk with FAT takes no files over 4 GB, so format it as exFAT or NTFS.
- Places of a failing source that cannot be read are tried again at the end, counted, and filled with zeros on the target.
- If you stop the clone or a disk is unplugged, the target is not complete. It then has no partition table, and an image has a name that ends in `.incomplete`.
- Locked volumes are copied as they are and stay locked. In another PC, BitLocker can ask for its recovery key.
- Tools that write, and the stress test, run one at a time. The PC cannot be restarted from the menu meanwhile.

We have tested this in virtual machines, with a disk laid out like that of Windows and with Debian and Fedora, which start from the clone with UEFI and with BIOS. We have not tested the start of a cloned Windows.

## Stress test

Use this for a PC that crashes, freezes or switches off at random. It puts full load on the processor and writes and reads back about 60% of the free memory the whole time. Nothing is written to the disks.

Plug in the charger of a laptop first. Choose 5 minutes for a quick look, 15 minutes to find most faults, or 1 hour for a PC that crashes rarely.

| Result | What to do |
|---|---|
| The processor calculates wrong | Overclocking, the processor, the mainboard or the power supply can be the cause. |
| The memory is faulty | Test the modules one at a time. |
| The processor got too hot | Clean the fan and the vents, and renew the thermal paste. |
| The PC switches off or restarts | The cause is heat or a weak power supply. The app remembers how long the test ran and how hot the PC was. |

The test ends early if the processor gets clearly hotter than its limit, or if the battery is nearly empty. The graphics card is not tested. A test without a fault does not rule out a hardware problem.

## Erase a disk

Use this before a PC is sold, given away or thrown away. **It cannot be undone.** Copy what you still need first.

1. Choose “Erase disk”, then the disk. The dongle and disks in use are not offered. Each disk of the PC has to be erased on its own.
2. Read the plan. It shows what is on the disk now, and how it will be erased.
3. Type the last 4 characters of the serial number of the disk. They are on its label, too.
4. Confirm once more.

SSDs in the PC get the command to erase themselves, if they have one. This is usually done in minutes and cannot be stopped. It also reaches the spare parts of the SSD that no PC can see.

All other disks are overwritten with zeros once, which takes hours for a large disk. If you stop it, the disk is only partly erased. This way is also used for SATA SSDs whose erase command is blocked by the BIOS.

Afterwards, places that had content before are read again, to see that it is gone.

What to know:

- Overwriting an SSD or a USB stick does not reach its spare parts. A laboratory could still find remains there. The plan tells you if this is the case.
- Places that a failing disk cannot write any more keep their content. They are counted. Destroy the disk if it matters.
- This is no certified erasure, and there is no certificate.

We have tested this in virtual machines. The erase commands of real SSDs have not been tested yet.

## Windows crashes

Shows the last crashes, sudden shutdowns and hardware errors of Windows, and what they usually mean.

## Repair Linux

Installs the boot loader again if the PC does not start its Linux any more. It works with Debian, Ubuntu, Fedora, Arch, openSUSE and systems made from them, if they use GRUB, on a 64-bit PC. It does not handle LVM, RAID or encrypted systems.

It first shows what it will do and asks you. If the disk is failing, copy the files first. With UEFI, Fedora may need a network cable.

## Reset a password

Use this when the owner of the PC cannot sign in any more. It writes to the disk, so it shows what it will do and asks first.

1. Choose “Reset password”. It lists the accounts of every Windows and Linux on a readable disk.
2. Choose the account.
3. On **Linux**, type the new password twice and choose “Reset password”. If the account was locked, it is unlocked.
4. On **Windows**, choose “Clear password”. Then start Windows, sign in with no password, and set a new one there.

::: warning Windows forgets its secrets
When a Windows password is cleared, files encrypted by Windows (EFS) and saved secrets become unreadable: Credential Manager, saved Wi-Fi and browser passwords, and anything kept with DPAPI. The rest of the files are untouched.
:::

- If the account signs in with a Microsoft account, clearing the local password may not let it in. Reset that password at [account.microsoft.com](https://account.microsoft.com).
- A Linux home folder that is encrypted with the login password (ecryptfs) can no longer be opened after a reset. Full-disk encryption (LUKS) is not affected.
- If Windows is asleep or was switched off hard, the tool changes nothing. Start Windows and shut it down with Restart first.

### Unlock an encrypted disk

The files and accounts on an encrypted disk stay hidden until you open it with its key. In “Reset password”, choose “Unlock an encrypted disk” and type a BitLocker recovery key or password, or a LUKS passphrase. The disk then stays open for all tools until the PC restarts.

The assistant can neither reset a password nor open a disk. [Security](/guide/security#resetting-a-password-and-the-key-of-an-encrypted-disk) explains where the password and the key go.

## Network shares

Several tools can use a shared folder of another PC or a NAS. Choose “Network share” and write its address as `//server/share`. For NFS, write `server:/folder`. If it needs a name and a password, enter those of the share.

The share stays open until the PC restarts, for the PC and the app. What happens to the password is in [Security](/guide/security#the-password-of-a-network-share).

## Desktop

“Desktop” on the left loads a desktop with windows from the SD card and opens it. This takes one to two minutes the first time. The dongle has to stay plugged in until it is open.

| Program | For |
|---|---|
| Partitions (KDE Partition Manager) | create, delete, resize, copy and check partitions |
| Files | look at disks and copy files |
| Terminal | a command line |
| Firefox | the web and PDF files |
| Text editor, Pictures, Archives, Processes | text files, photos, ZIP and 7z files, and what runs on the PC |

Partitions changes nothing until you press “Apply”. Files opens a disk of the PC so that it can be changed, unlike “Rescue files”, which only reads it.

Firefox loads when you open it for the first time, in about one and a half minutes. It needs a network cable, and a PC with 2 GB of memory or more is better for it.

The arrow at the bottom right goes back to the rescue system, and the desktop stays open. “Close the desktop” in the menu ends all its programs and closes the disks it has opened. There is no sound.

## Which PCs it starts on

- The PC needs a processor from Intel or AMD and at least 1 GB of memory. The oldest that work are the Pentium 4, the Pentium M and the Athlon 64. It does not start on PCs with ARM or on Macs with Apple chips.
- The PC must be able to start from a DVD drive on USB. Nearly all can. Very old ones only start from a built-in drive.
- If Secure Boot is set to “Microsoft only”, allow “Microsoft 3rd Party UEFI CA” in the BIOS.
- The memory test needs Secure Boot to be off.
- There is no Wi-Fi. Use a network cable if you need the network.

::: warning BitLocker
If you change something about Secure Boot, Windows can ask for the recovery key of BitLocker at its next start. Have the key ready before you change it.
:::

We have tested the start in virtual machines: with UEFI (64-bit and 32-bit), with Secure Boot and the signatures of Microsoft from 2011 and from 2023, with a legacy BIOS on 64-bit and 32-bit processors, and with MBR and GPT disks.

## Your own tools

Programs in the directory `tools` of the SD card are in `/media/dongle` in the rescue system. Only files directly in `tools` count, up to 48 together with the files `rescue-….pack` and `rescue32-….pack`, which belong to the rescue system. Names have letters, digits, `-`, `_` and `.`.
