# What it is

rdbg is a tool for fixing computers. You plug a small USB dongle into the PC and connect to it from your phone or computer. You then have the screen, a terminal, the files, the keyboard and the mouse of that PC.

| Part | Where it runs | What it does |
|---|---|---|
| App | Your phone or computer, with Android, Linux or Windows | You work here. |
| Dongle | A USB port of the PC | Passes data on, and is a keyboard, a mouse and a drive. |
| Agent | The PC, with Windows or Linux | Runs commands, moves files and shows the screen. |

The app reaches the dongle over Bluetooth, and the dongle reaches the agent over USB, so the PC needs no network. Nothing is installed on it: the agent starts from `RDBG`, a small read-only drive that the dongle shows to the PC. Your own files on the SD card do not appear there.

You can use it when the PC has no network or when its keyboard or mouse is broken, also in the BIOS and at the login screen. If the system does not start, the dongle can start a [rescue system](/guide/rescue). The [assistant](/guide/assistant) can help to find the cause of a problem.

## What it may be used for

Use it only on computers that you own, or that their owner has asked you to maintain. In many countries it is a crime to use somebody's computer without permission.

The dongle and the PC both [show what is being done](/guide/security#what-the-person-at-the-pc-sees), and the person at the PC can end the session at any time. rdbg does not hide, stay on the PC, work around antivirus programs or collect passwords. Those things will not be added.

## Limits

- Bluetooth is slow. We measured 60 KB/s from the PC and 25 KB/s to it with one adapter on Linux. For files of more than one or two megabytes, use a USB stick or let the PC download them.
- The agent needs Windows 10 or newer, or Linux. See [Supported systems](/guide/systems) for the processors.
- The apps for Windows, the Mac and the iPhone have not been tried with a dongle yet. They are not signed.
- The rescue system needs a processor from Intel or AMD.
