# Security

This tool gives full control of a PC. This page explains who has it and how it is protected.

## What the person at the PC sees

<DeviceScreen />

- **On the dongle**: the red line appears while text is typed, keys are pressed or the mouse is moved. If the board has an LED, it turns red at the same time.
- **On the PC**: the agent has a window, on Linux a terminal. It shows whether the agent has administrator rights and everything that is done. It says so while the screen is being watched.
- **Closing the window ends the session**, together with the programs that were started in it. Unplugging the dongle does the same.

The start command is typed in a visible window. Windows asks for administrator rights as usual, and nothing in the tool answers that question.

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

## What is stored

| Where | What |
|---|---|
| Dongle | The keys of paired devices, its board settings and whether it is in rescue mode |
| SD card | The agent, keyboard layouts and rescue system. The PC can only read it. |
| App | Your settings and actions. The key for Claude is in the Keystore or keyring. |
| PC | Nothing, unless you change something there yourself |

Anybody who has the dongle in their hands can write other firmware onto it or change the files on the card. Keep it like a key.

## If you use Claude

What Claude sees goes to the Claude API. See [What leaves your phone](/guide/claude#connect-claude-in-the-app).
