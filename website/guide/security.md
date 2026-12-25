# Security

This tool gives full control of a PC. This page explains who has it and how it is protected.

## What the person at the PC sees

<DeviceScreen />

- **On the dongle**: the whole display turns red while text is typed, keys are pressed or the mouse is moved. If the board has an LED, it turns red at the same time.
- **On the PC**: the agent has a window, on Linux a terminal. It shows whether the agent has administrator rights and everything that is done. It says so while the screen is being watched.
- **Closing the window ends the session**, together with the programs that were started in it. Unplugging the dongle does the same.

The start command is typed where everybody can see it. The PC asks for administrator rights as usual, and the person there answers. The exception is a [Linux without a desktop](/guide/bare-linux): there you enter the password in the app.

## Pairing

The dongle accepts commands only from paired devices. A new one can pair

- while the dongle knows no device at all, or
- for 60 seconds after somebody has pressed its button.

Hold the button for 10 seconds to forget all paired devices, for example after you have lost your phone. The display counts down. The next device to connect can then pair.

::: warning Pair where nobody else is close
Bluetooth pairs without a code here. An attacker within range who is active at the very moment of pairing could get in between. Later connections are protected by the keys of that pairing.
:::

A dongle that nobody has paired yet accepts the first device that comes. Pair it before you leave it somewhere.

## Encryption

There are two layers:

1. The Bluetooth connection between the app and the dongle is encrypted with the keys of the pairing.
2. The data between the app and the agent is encrypted a second time, from one end to the other, with the [Noise protocol](https://noiseprotocol.org/noise.html). The dongle only passes it on and cannot read it.

The second layer does not check who is at the other end. It relies on the paired app and the dongle, so pair with care.

Key presses, mouse movements and settings go to the dongle itself. They are only protected by the first layer.

## The password of a console

To start the agent on a [Linux without a desktop](/guide/bare-linux), you enter the password of a user of the PC in the app. This is what happens to it:

- The app sends it to the dongle, and the dongle types it. It passes through the dongle like everything that the dongle types, so only the first layer protects it on the way.
- The app keeps it until the agent runs, for three minutes at most, because `sudo` usually asks a second time. It is not stored, neither in the app nor on the dongle.
- It is not in the list of activities. The user name and the number of the console are.
- The assistant and Claude Code cannot see it, and they cannot start this sign-in.
- Android takes no screenshots of the page while you enter it.

Before that, the dongle types three harmless characters. They show whether the PC is really waiting for a login. If you confirm this without looking, the password can end up readable on the screen.

## The password of a network share

In the [rescue system](/guide/rescue#network-shares) you can open a network share in the app with a name and a password:

- The app sends the password to the agent, through both layers of encryption. The dongle cannot read it.
- On the PC it goes through a pipe that only root can read and that is removed at once. It is in no command, no file, no list of activities and not in the window of the agent. The address and the name are.
- The app does not keep it. Android takes no screenshots while you enter it.
- The assistant and Claude Code cannot see it. But an open share is open for everything that runs in the rescue system, so the assistant can read and write files there until the PC restarts or you close it with `rescue-share close`.

## Resetting a password, and the key of an encrypted disk

In the [rescue system](/guide/rescue#reset-a-password) you can set a new password for a Windows or Linux account, and open an encrypted disk (BitLocker, LUKS or FileVault) with its key. Both are only for the technician at the PC, who may service it.

- The new password and the disk key travel like a share password: through both layers of encryption, then a pipe on the PC that only root can read and that is removed at once. Neither is ever a command-line argument, and neither is in a file, a log, the list of activities or the window of the agent.
- The app does not keep them, and Android takes no screenshots while you enter them.
- **The assistant and Claude Code cannot reset a password and cannot open a disk, and they never see the new password or the key.** The assistant can list the accounts and locked disks, and once you have opened a disk it can read it like any other, but it cannot set a password or unlock anything itself.
- Nothing is cracked: opening an encrypted disk needs the real key. The rescue system never bypasses encryption.
- A password reset is overt. It writes to the disk, shows on the screen and in the activity list, and does not hide that it happened or change any timestamps.

## What is stored

| Where | What |
|---|---|
| Dongle | The keys of paired devices, its board settings and whether it is in rescue mode |
| SD card | The agent, keyboard layouts and rescue system. The PC can only read it. |
| App | Your settings, actions and chats with the assistant. Chats hold what it read on the PC and are not encrypted. Keys and sign-ins are in the Keystore or keyring. |
| PC | Nothing, unless you change something there yourself |

Anybody who has the dongle in their hands can write other firmware onto it or change the files on the card. Keep it like a key.

## If you use the assistant

What it sees goes to the provider that you chose. See [What leaves your phone](/guide/assistant#connect-a-provider).
