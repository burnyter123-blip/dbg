# Security

This tool gives full control of a PC.

## What the person at the PC sees

<DeviceScreen />

- The whole display of the dongle turns red while text is typed, keys are pressed or the mouse is moved. If the board has an LED, it turns red too.
- The agent has a window on the PC, on Linux a terminal. It lists everything that is done, and shows whether the agent has administrator rights and whether the screen is being watched.
- Closing that window or unplugging the dongle ends the session, together with the programs that were started in it.

The start command is typed where everybody can see it. The PC asks for administrator rights as usual, and the person there answers. Only on a [Linux without a desktop](/guide/bare-linux) do you enter the password in the app.

## Pairing

The dongle accepts commands only from paired devices. A new one can pair while the dongle knows no device at all, or for 60 seconds after somebody has pressed its button.

A dongle that nobody has paired yet accepts the first device that comes. Pair it before you leave it somewhere.

To forget all paired devices, for example after you have lost your phone, hold the button for 10 seconds. The display counts down. The next device to connect can then pair.

::: warning Pair where nobody else is close
Bluetooth pairs without a code here. An attacker within range who is active at the very moment of pairing could get in between. Later connections are protected by the keys of that pairing.
:::

## Encryption

1. The Bluetooth connection between the app and the dongle is encrypted with the keys of the pairing.
2. The data between the app and the agent is also encrypted from one end to the other, with the [Noise protocol](https://noiseprotocol.org/noise.html). The dongle cannot read it.

The second layer does not check who is at the other end. It relies on the paired app and the dongle.

Key presses, mouse movements and settings go to the dongle itself, so only the first layer protects them.

## Passwords and keys

The app stores none of the passwords and keys below, and they are not in the list of activities. The assistant and Claude Code cannot see them. Android takes no screenshots while you enter them.

### The password of a console

To start the agent on a [Linux without a desktop](/guide/bare-linux), you enter the password of a user of the PC in the app.

- The dongle types it, so only the first layer of encryption protects it on the way. The dongle does not store it.
- The app keeps it in memory until the agent runs, for three minutes at most, because `sudo` usually asks a second time.
- The user name and the number of the console are in the list of activities.
- The assistant and Claude Code cannot start this sign-in.

Before that, the dongle types four harmless characters. They show whether the PC is really waiting for a login. If you confirm this without looking, the password can end up readable on the screen.

### The password of a network share

A password for a [network share](/guide/rescue#network-shares) goes to the agent through both layers of encryption. On the PC it passes through a pipe that only root can read and that is removed at once. It is in no command and no file, and not in the window of the agent. The address and the name are.

An open share is open for everything that runs in the rescue system. The assistant can read and write files there until the PC restarts or you close it with `rescue-share close`.

### Resetting a password, and the key of an encrypted disk

The new password for an [account](/guide/rescue#reset-a-password) and the key of an [encrypted disk](/guide/rescue#unlock-an-encrypted-disk) travel the same way as the password of a share.

- The assistant can list the accounts and locked disks, but it cannot reset a password or open a disk. Once you have opened a disk, it can read it like any other.
- Opening an encrypted disk needs the real key. The rescue system does not bypass encryption.
- A password reset writes to the disk and shows on the screen and in the activity list. It does not change any timestamps to hide that it happened.

## What is stored

| Where | What |
|---|---|
| Dongle | The keys of paired devices, its board settings, whether it is in rescue mode, and the [Wi-Fi passwords](/guide/network#the-password-on-the-dongle), not encrypted |
| SD card | The agent, keyboard layouts, rescue system and images |
| App | Your settings, actions and chats with the assistant. Chats hold what it read on the PC and are not encrypted. Keys and sign-ins are in the Keystore or keyring. |
| PC | Nothing, unless you change something there yourself |

Anybody who has the dongle in their hands can write other firmware onto it or change the files on the card. Keep it like a key.

If you use the assistant, what it sees [goes to the provider](/guide/assistant#connect-a-provider) that you chose.
