# What it is

rdbg is a tool for fixing computers. You plug a small USB dongle into the PC and connect to the dongle from your phone or computer. You then have the screen, a terminal, the files, the keyboard and the mouse of that PC.

It has three parts:

| Part | Where it runs | What it does |
|---|---|---|
| App | Your phone or computer, with Android, Linux or Windows | You work here. |
| Dongle | A USB port of the PC | Passes data on, and is a keyboard, a mouse and a drive. |
| Agent | The PC, with Windows or Linux | Runs commands, moves files and shows the screen. |

The app and the dongle talk over Bluetooth. The dongle and the agent talk over USB. The PC needs no network, and nothing is installed on it: the agent is one program that starts from the drive of the dongle. The PC does not get the SD card. The dongle makes up a small drive named `RDBG` that it can only read, and that holds nothing but the agents.

## When it helps

- **The PC has no network**, and you need to find out why.
- **Its keyboard or mouse is broken.** The dongle replaces both. It also works in the BIOS and at the login screen.
- **The system does not start.** The dongle can start the PC with a [rescue system](/guide/rescue).
- **You want help with the diagnosis.** The [assistant](/guide/assistant) can look at the PC and tell you what it finds.

## What it may be used for

Use it only on computers that you own, or that their owner has asked you to maintain. In many countries it is a crime to use somebody's computer without permission.

The tool is made for support where everybody knows about it:

- The dongle shows on its display when it presses keys or moves the mouse.
- The agent has a window on the PC. It lists what is being done and says when somebody watches the screen. Closing it ends the session.
- The PC asks for administrator rights as usual, and the person there answers. Only for a [Linux without a desktop](/guide/bare-linux) do you enter a password in the app, which the dongle types.
- When the dongle is unplugged, the agent ends.

It does not hide, does not stay on the PC, does not work around antivirus programs and does not collect passwords. Those things will not be added.

## Limits

- **Bluetooth is slow.** We measured 60 KB/s from the PC and 25 KB/s to it with one Bluetooth adapter on Linux. For files of more than one or two megabytes, a USB stick is faster.
- **The agent needs Windows 10 or newer or Linux.** It runs on processors from Intel and AMD and on ARM. See [Supported systems](/guide/systems).
- **There is no app for macOS.** The apps for Windows and for the iPhone are new and have not been tried on a real device yet. The one for the iPhone has to be signed by you.
- **The rescue system needs a 64-bit processor from Intel or AMD.**
- **While the dongle is a [network card for the PC](/guide/network), the agent only connects if the address of the dongle is the usual one.**
