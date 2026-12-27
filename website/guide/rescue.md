# Rescue system

If the PC does not start any more, it can start a small Debian Linux from the dongle. The agent runs in it with all rights, so you can use the terminal, the files and the assistant as usual.

It is loaded into memory. It only reads the disks of the PC until you decide otherwise.

It is on the SD card if “With the rescue system” was ticked when the card was filled. If not, [add it with the flasher](/guide/getting-started#update).

## Start it

1. Choose “Rescue mode” in the app and turn it on. The dongle is now a DVD drive and a keyboard. A running agent ends.
2. Restart the PC and press the key for its boot menu. The app has buttons for these keys.
3. Choose the DVD drive on USB. It is called “rdbg DVD drive”, or “USB CD/DVD” on older PCs.
4. Wait. Loading takes a bit more than a minute. A USB hub can make it slower.
5. The agent connects by itself.

| Maker | Key for the boot menu |
|---|---|
| Dell, Lenovo, Acer | F12 |
| HP | F9 or Esc |
| Asus | F8 or Esc |
| MSI | F11 |

The dongle stays in this mode when the PC cuts its power during the restart.

**Keep the dongle plugged in for another minute.** The checks work at once. Larger tools, for example for cloning, and drivers for rare hardware load in the background. If you need one before it is there, it is loaded next and a bar shows how far it is, on the PC, in the app and in the terminal. You do not have to do anything. After that the PC needs the dongle only for the connection to the app.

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

**Recover files** finds files that were deleted and volumes that are missing. See [Recover lost files](#recover-lost-files).

**Clone disk** copies a whole disk: to another disk, to an image on a USB disk or a network share, or from an image back to a disk. See [Clone a disk](#clone-a-disk).

**Stress test** loads the processor and the memory and watches the heat, for a PC that crashes at random. See [Stress test](#stress-test).

**Erase disk** erases all of a disk before a PC is sold or thrown away. See [Erase a disk](#erase-a-disk).

**Windows crashes** shows the last crashes, sudden shutdowns and hardware errors of Windows, and what they usually mean.

**Repair Linux** installs the boot loader of a Linux again if the PC does not start it any more. It works with Debian, Ubuntu, Fedora, Arch, openSUSE and systems made from them, if they use GRUB. It first shows what it will do and asks you. If the disk is failing, copy the files first. With UEFI, Fedora may need a network cable.

**Reset password** sets a new password for a Windows or Linux account when nobody can sign in any more. It finds the accounts by itself, you choose one, and you type the new password (on Windows it clears the password instead). See [Reset a password](#reset-a-password).

Encrypted volumes are shown as locked. Their files cannot be read here.

Alt+F2 opens the checks as a text menu, Alt+F3 a command line, and Alt+F1 goes back.

## Recover lost files

Do not use the disk any more until its files are saved. Whatever is written to it, also by Windows itself, can overwrite what you look for. Start the rescue system instead, choose “Recover files”, and say what happened:

- **Files were deleted** shows the deleted files of a volume in the folders they were in, with their names. Files from an emptied recycle bin have their old names and folders again. You can show only pictures, documents, videos, music or archives, tick what you want, or save all. This works with NTFS, FAT, exFAT and HFS+. Linux file systems do not keep the names of deleted files.
- **A volume is missing** looks for volumes that a disk does not list any more, for example after its partition table was deleted or damaged. You can look at the files of a volume that was found and copy them. You can also put it back, so that the PC lists it again.
- **Nothing else helped** looks for files by their content. It also works on a formatted or damaged disk. Files found this way have no names. They are sorted into folders by kind, and small pictures, which often come from programs, get a folder of their own. A large disk can take many hours. You can stop it, and what was found until then stays.

Files are saved to a USB disk or a network share, into a new folder called “Recovered files”. They never go to the disk that is searched, because this could overwrite the rest. The searched disk is only read. The one exception is “Put it back”, which writes to the partition table: it first shows what it will do, and you can undo it until the rescue system ends.

What to expect:

- **SSDs** usually erase deleted files for good within minutes. There is often nothing left to find. A lost volume can still be found.
- **“Partly overwritten”** means that something else already uses a part of the file. It may not open.
- **If a disk is failing**, clone it first and search the clone. Long searches can finish off a failing disk.
- **Encrypted volumes** must be opened with their key first, see [Unlock an encrypted disk](#unlock-an-encrypted-disk).

## Stress test

Use this for a PC that crashes, freezes or switches off at random. All cores calculate at full load, and about 60% of the free memory is written and read back the whole time. The processor and the memory get as hot as they can. Nothing is written to the disks of the PC.

Choose how long: 5 minutes for a quick look, 15 minutes to find most faults, or 1 hour for a PC that crashes rarely. Plug in the charger of a laptop first.

While it runs, you see the heat of the processor with its limit, its speed, and the faults found until then. At the end it tells what it found:

- **The processor calculates wrong:** one core gave another result than the rest. Overclocking, the processor, the mainboard or the power supply can be the cause.
- **The memory is faulty:** it did not keep what was written. Test the modules one at a time.
- **The processor got too hot:** clean the fan and the vents, and renew the thermal paste.
- **The PC switches off or restarts:** this is a result, too. The cause is heat or a weak power supply. The app remembers the last values and tells you how long the test ran and how hot the PC was.

A processor protects itself: at its limit it becomes slower. The test ends early if it gets clearly hotter than that, or if the battery is nearly empty. The graphics card is not tested. A test without a fault makes a hardware problem less likely, but does not rule it out.

## Erase a disk

Use this before a PC is sold, given away or thrown away. **It cannot be undone.** Copy what you still need first.

1. Choose “Erase disk”, then the disk. The dongle and disks in use are not offered.
2. Read the plan. It shows what is on the disk now, and how it will be erased.
3. Type the last 4 characters of the serial number of the disk. They are on its label, too. The button stays off until they are right.
4. Confirm once more.

The way depends on the disk:

- **SSDs in the PC** get the command to erase themselves, if they have one. This is usually done in minutes, and also reaches the spare parts of the SSD that no PC can see. It cannot be stopped.
- **Hard disks, USB disks and all others** are overwritten with zeros once. This takes hours for a large disk. You can stop it, but then the disk is only partly erased.

Afterwards, places that had content before are read again, to see that it is gone.

What you should know:

- Overwriting an SSD or a USB stick does not reach its spare parts. A laboratory could still find remains there. The plan tells you if this is the case.
- Places that a failing disk cannot write any more keep their content. They are counted. Destroy the disk if it matters.
- The BIOS of some PCs blocks the erase command of SATA SSDs. The SSD is then overwritten.
- Erase each disk of the PC on its own.
- This is no certified erasure, and there is no certificate.

We have tested this in virtual machines. The erase commands of real SSDs have not been tested yet.

## Clone a disk

Use this to move a PC to another disk, or to keep a copy of it before a repair. The source is only read.

1. Choose “Clone disk”, then the source: a disk, or an image file.
2. Choose the target. **Everything on it is lost.** The dongle, the source and disks in use are not offered. For an image, choose a USB disk or a share, the folder and a name.
3. Read the plan. It shows both disks with their size, serial number and volumes, now and afterwards.
4. Choose “Clone” and confirm the name of the target.

Three options are in the plan:

- **Use the whole target** is on if the target is larger. The last volume then grows, if it is NTFS, ext4, Btrfs or XFS. A small recovery partition of Windows behind it moves to the end of the disk.
- **Compare afterwards** reads the source and the target once more.
- **Copy every sector** also copies the parts that no file uses. Without it, only the used parts of the file systems are copied, and everything else exactly. This is faster, and all your files are there.

What you should know:

- A smaller target works if all volumes of the source fit on it. Volumes are not made smaller.
- An image is a raw image (`.img`). It is as large as the disk, but empty parts take no room if the USB disk or the server can leave them out. A disk with FAT takes no files over 4 GB; format it as exFAT or NTFS.
- If the source is failing, places that cannot be read are tried again at the end and counted. On the target they are filled with zeros.
- If you stop the clone or a disk is unplugged, the target is not complete. It then has no partition table, and an image has a name that ends in `.incomplete`.
- The clone has the same ids as the original. Do not start a PC with both connected.
- Locked volumes are copied as they are and stay locked. In another PC, BitLocker can ask for its recovery key.
- The clone goes on without the app. The tools that write, and the stress test, run one at a time, and the PC cannot be restarted from the menu meanwhile.

We have tested this in virtual machines, with a disk laid out like that of Windows and with Debian and Fedora, which start from the clone with UEFI and with BIOS. We have not tested the start of a cloned Windows.

## Reset a password

Use this when someone has forgotten the password of their own PC and cannot sign in. The technician is at the PC, and the owner may have it serviced. It writes to the disk, so it shows what it will do and asks first.

1. Choose “Reset password”. It lists every Windows and Linux on a readable disk, with their accounts.
2. Choose the account.
3. On **Linux**, type the new password twice and choose “Reset password”. The account is set to this password, and unlocked if it was locked.
4. On **Windows**, choose “Clear password”. Windows does not let a password be set from outside in a way that holds, so the tool clears it instead: start Windows, sign in with no password, and set a new one there.

What you should know:

- **Windows forgets its secrets.** When a Windows password is cleared, files encrypted by Windows (EFS) and saved secrets become unreadable: Credential Manager, saved Wi-Fi and browser passwords, and anything kept with DPAPI. The rest of the files are untouched.
- **Microsoft accounts are different.** If the account signs in online with a Microsoft account, clearing the local password may not let it in. Reset that at [account.microsoft.com](https://account.microsoft.com). A local account is reset here.
- **Linux home folders.** If the home folder is encrypted with the login password (ecryptfs), it can no longer be opened after a reset. Full-disk encryption (LUKS) is not affected; it has its own key.
- **Windows must be shut down properly.** If it is asleep or was switched off hard, the tool changes nothing and asks you to start Windows and shut it down with Restart first.
- **The assistant never does this.** Resetting a password is only for the technician, in the app or on the screen. It can see the accounts but cannot set a password, and never sees the one you type.

### Unlock an encrypted disk

An encrypted disk (BitLocker, LUKS or FileVault) shows up as locked, and its accounts and files stay hidden until you open it with its key. In Reset password (and the key also helps Rescue files and Clone disk see the disk), choose “Unlock an encrypted disk” and type the key: a BitLocker recovery key or password, a LUKS passphrase, or a FileVault password. Nothing is cracked — you need the real key, which is why it is proof that you may open the disk. Once open, the accounts on it appear. The disk stays open until the PC restarts.

## Network shares

Rescue files and Clone disk can use a shared folder of another PC or a NAS. Choose “Network share” and write its address as `//server/share`. For NFS, write `server:/folder`. If it needs a name and a password, enter those of the share.

The share stays open until the PC restarts. You can open it on the PC or in the app, and both can use it. What happens to the password is in [Security](/guide/security#the-password-of-a-network-share).

## In the app

The app has the same tools while the PC runs the rescue system. The first page shows the health of the PC with the same ring and lists the checks. Windows crashes, Stress test, Rescue files, Recover files, Clone disk, Repair Linux, Reset password and Erase disk are under “Rescue”: on Linux in the list on the left, on Android on the first page.

You can start something in the app and watch it on the PC, or the other way round. A copy or a clone goes on when the app loses the connection, and the app shows it again when it is back.

There is no “Screen” in the app, because the rescue system has no desktop for it.

If the app says that the rescue system is older than the app, [update the SD card with the flasher](/guide/getting-started#update).

## Which PCs it starts on

We have tested the start in virtual machines:

- with UEFI
- with UEFI and Secure Boot, with the signatures of Microsoft from 2011 and from 2023
- with a legacy BIOS, with 64-bit and with 32-bit processors
- with a 32-bit UEFI
- with MBR and with GPT disks

It has these limits:

- **It needs a processor from Intel or AMD** and at least 1 GB of memory. A 64-bit one runs a 64-bit system, others a 32-bit system with the same tools. The oldest that work are the Pentium 4, the Pentium M and the Athlon 64. It does not start on PCs with ARM or on Macs with Apple chips.
- **The PC must be able to start from a DVD drive on USB.** Nearly all can. Very old ones only start from a built-in drive.
- **Some PCs only trust Microsoft.** If Secure Boot is set to “Microsoft only”, allow “Microsoft 3rd Party UEFI CA” in the BIOS.
- **There is no Wi-Fi.** Use a network cable if you need the network.
- **The memory test needs Secure Boot to be off.**
- **Repair Linux needs a 64-bit PC.** It does not handle LVM, RAID or encrypted systems. It then changes nothing and says so.

::: warning BitLocker
If you change something about Secure Boot, Windows can ask for the recovery key of BitLocker at its next start. Have the key ready before you change it.
:::

## Your own tools

Programs in the directory `tools` of the SD card are available in the rescue system, which finds them in `/media/dongle`. The files `rescue-….pack` and `rescue32-….pack` there belong to the rescue system; leave them. Only files directly in `tools` count, up to 48 together with these, with names of letters, digits, `-`, `_` and `.`. Once the PC starts again from its own disk, the dongle shows the agents instead. The dongle can also show other images to the PC, see [Start the PC from an image](/guide/images).

## End it

Restart the PC or switch it off. The rescue mode ends by itself once the system is in memory, so the PC then starts from its own disk again. If you have not used it, choose “End rescue mode” in the app.
