# Supported systems

Choose the system of the PC in the app, so that the dongle presses the right keys to start the agent. If yours is not in the list, choose “Other Linux” and the desktop. For a PC without a desktop, choose [“Bare Linux”](/guide/bare-linux).

## Processors

The start chooses the right agent for the processor by itself.

| | Processor | Tried |
|---|---|---|
| Windows | Intel or AMD, 64-bit | Yes |
| Windows | Intel or AMD, 32-bit | Only that it starts, in Wine |
| Windows | ARM, 64-bit | Not yet |
| Linux | Intel or AMD, 64-bit | Yes |
| Linux | ARM, 64-bit, such as a Raspberry Pi 3 or newer | In an emulator |
| Linux | ARM, 32-bit (ARMv7) | In an emulator |
| Linux | Intel or AMD, 32-bit | In an emulator |

On Linux with Wayland, the screen can be seen only on 64-bit processors. The older Raspberry Pi 1 and Zero (ARMv6) have no agent.

## Systems

“Tested” means that the start was tried with that version, in the place named behind it. “From documentation” means that the keys come from the documents or the source code of the system, and nobody has tried the start there. The first desktop is the usual one.

<SystemList />

## How each desktop starts

The dongle presses these keys and then types the command. Somebody must be signed in, with the desktop unlocked.

<DesktopList />

If somebody has changed these keys on the PC, [start the agent another way](/guide/troubleshooting#nothing-happens-on-linux).
