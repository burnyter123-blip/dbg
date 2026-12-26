# Start the PC from an image

The dongle can act as a DVD drive or as a USB stick with an image from its SD card in it. The PC starts from it as from the real thing: an installer of Windows or Linux, a live system, a memory test. No agent is needed, and nothing has to run on the PC.

This is separate from the [rescue system](/guide/rescue), which is one fixed image with its own page in the app.

## Put an image on the card

Images go on the SD card of the dongle, over the cable:

1. Open “Firmware over USB” in the app on Linux or Android and plug the dongle into the phone or the computer.
2. Open the SD card and choose “Add an image”. Take an `.iso` file or a raw disk image (`.img`).

The dongle writes at most about 1 MB per second, so 1 GB takes a quarter of an hour or more and a Windows ISO well over an hour. You can also put the card into a card reader and copy the file into the directory `images` yourself:

- The name has up to 32 letters, digits, `-` and `_`, and ends in `.iso` or `.img`. The app renames a file that does not fit.
- The card is FAT32, which holds no file of 4 GB or more. A larger image is stored in pieces of the same size: `win11.iso`, `win11.iso.1`, `win11.iso.2` and so on, only the last one may be smaller. The app does this by itself with pieces of 1 GiB. By hand, on Linux: `split -b 1G -d -a 1 win11.iso piece` and then rename `piece0` to `win11.iso`, `piece1` to `win11.iso.1` and so on.

## Put it in

1. Open “Start from an image” in the menu of the app. It lists the images on the card.
2. Choose one, and how the dongle shows it to the PC:

| As | For | Good to know |
|---|---|---|
| DVD drive | every `.iso`, also those of Windows | The PC must be able to start from a USB DVD drive. Nearly all can. |
| USB stick | `.img`, and an `.iso` that is laid out for a stick too, as those of most Linux systems are | Every PC starts from a stick. |

The app marks what fits the image, and does not offer what cannot work.

3. Restart the PC and open its boot menu, often with F12, F8, F9, F11 or Esc. The keyboard page of the app presses these keys through the dongle. Choose the entry of the dongle, which is called `rdbg`.

The image stays in until you choose “Take it out”, also when the dongle is unplugged in between, so that the PC finds it again after each restart of an installation. A PC that ejects the drive takes it out as well.

## What to expect

- **It is slow.** The dongle is a USB 1.1 device: at most about 1 MB per second. A small Linux starts within minutes. A Windows setup reads several gigabytes and takes over an hour.
- **The PC can only read.** A system that wants to write to its stick, such as Tails with a persistent volume, does not run.
- **No agent, no network and no SD card over USB while an image is in.** The dongle is then only the drive and a keyboard and mouse. Turn the [network for the PC](/guide/network) off before you put an image in.
- **We tried it** with a small ISO that is stored in three pieces: Linux reads it without a wrong byte, and a virtual PC starts from it. We have not yet started a real PC or a Windows setup from it.
