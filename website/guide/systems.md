# Supported systems

You choose the system of the PC in the app. The app then knows which keys open a place for the start command. The list below is the same one that the app uses.

- **The agent runs on these processors.** The dongle carries one agent for each, and the start chooses the right one.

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
- **“Tested”** means that the start was tried with that version. Behind it is where, such as in a virtual machine.
- **“From documentation”** means that the keys come from the documents or the source code of the system, and nobody has tried the start there.

If your system is not in the list, choose “Other Linux” and the desktop. A PC without a desktop is “Bare Linux”, see [Linux without a desktop](/guide/bare-linux).

## Systems

The first desktop is the usual one.

<SystemList />

## How each desktop starts

The start depends on the desktop and hardly on the distribution. The dongle presses these keys and then types the command. Somebody must be signed in, with the desktop unlocked.

<DesktopList />

If somebody has changed these keys on the PC, the start does not work. The [other ways](/guide/troubleshooting#nothing-happens-on-linux) still do.
