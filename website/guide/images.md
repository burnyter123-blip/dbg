# Start the PC from an image

The dongle can act as a DVD drive or a USB stick with an image from its SD card in it, such as an installer of Windows or Linux, a live system or a memory test. The PC starts from it without an agent. The [rescue system](/guide/rescue) has its own page in the app.

## Put an image on the card

1. Open “Firmware over USB” in the app on Linux or Android and plug the dongle into the phone or the computer.
2. Open the SD card and choose “Add an image”. Take an `.iso` file or a raw disk image (`.img`).

The dongle writes at most about 1 MB per second: 1 GB takes a quarter of an hour or more, a Windows ISO well over an hour.

### With a card reader

A card reader is faster. Copy the file into the directory `images` of the card:

- The name has up to 32 letters, digits, `-` and `_`, and ends in `.iso` or `.img`.
- The card is FAT32, which holds no file of 4 GB or more. Split a larger image into pieces of the same size, of which only the last may be smaller. On Linux: `split -b 1G -d -a 1 win11.iso piece`. Then rename `piece0` to `win11.iso`, `piece1` to `win11.iso.1`, `piece2` to `win11.iso.2` and so on.

The app renames and splits files by itself.

## Put it in

1. If the [network for the PC](/guide/network) is on, turn it off.
2. Open “Start from an image” in the menu of the app and choose an image.
3. Choose how the dongle shows it to the PC. The app marks what fits.

   | As | For | Good to know |
   |---|---|---|
   | DVD drive | Every `.iso`, also those of Windows | The PC must be able to start from a USB DVD drive. Nearly all can. |
   | USB stick | `.img`, and an `.iso` that is laid out for a stick too, as those of most Linux systems are | Every PC starts from a stick. |

4. Restart the PC and open its [boot menu](/guide/rescue#start-it). The keyboard page of the app can press the key for it. Choose the entry called `rdbg`.

The image stays in when the PC restarts or the dongle is unplugged, so an installation can go on. It comes out when you choose “Take it out” or when the PC ejects the drive.

## What to expect

- The PC reads at most about 1 MB per second. A small Linux starts within minutes. A Windows setup takes over an hour.
- The PC cannot write to the drive. A system that wants to write to its stick, such as Tails with a persistent volume, does not run.
- While an image is in, the dongle is only the drive, a keyboard and a mouse. There is no agent, no network, and no access to the SD card over USB.
- We tested this with a small ISO in three pieces: Linux reads it without a wrong byte, and a virtual PC starts from it. We have not yet started a real PC or a Windows setup from it.
