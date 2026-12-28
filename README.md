# rdbg

Fix computers from your phone. Plug a small USB dongle into the PC, connect to it over Bluetooth, and you have its screen, terminal, files, keyboard and mouse. If the system does not start, the dongle starts a rescue system.

[Website and documentation](https://burnyter123-blip.github.io/dbg/) · [Flash your device](https://burnyter123-blip.github.io/dbg/flash) · [Releases](https://github.com/burnyter123-blip/dbg/releases)

Use it only on computers that you own, or that their owner has asked you to maintain.

## How it fits together

```
PC                  Dongle                 Phone or computer
Agent   ◄── USB ──► Firmware ◄─ Bluetooth ─► App
crates/agent        firmware/              app/ and crates/app-core
```

The app and the agent encrypt what they send each other, so the dongle cannot read it. More is in [Architecture](website/development/architecture.md).

## What is where

| Folder | Content |
|---|---|
| `app/` | The app, in Flutter. The pages are in `lib/ui`, by subject |
| `crates/agent` | The program that runs on the PC |
| `crates/app-core` | The library below the app: connection, tools, simulator. `catalog.json` lists the known systems and keyboards |
| `crates/proto`, `crates/screen` | What app and agent share: the protocol with its encryption, and the live picture |
| `crates/wayland` | Helper of the agent for the screen under Wayland |
| `crates/dist` | Builds the rescue system, and packs the firmware and the files of the SD card for a release |
| `firmware/` | The dongle, an ESP32-S3. `components/core` does not depend on the chip, `main` does. `boards` has the settings of the known boards |
| `flasher/` | Writes the firmware and the SD card. In C, because the app and the website both use it |
| `rescue/` | The rescue system: `image` builds it, `rootfs` has its files and scripts, `tools` its small programs, `ui` its interface |
| `sdcard/` | What is on the SD card besides the agent and the rescue system |
| `actions/` | The actions of rdbg. Installed apps load them from this path, so it must not change |
| `website/` | The website with the documentation and the flasher for the browser |
| `release/` | The Dockerfile for the agents, the firmware and the apps for Android and Linux. `.github/workflows/release.yml` builds all parts into `dist/` and publishes them |

## Licence

Copyright (C) 2026 Mathias Wagner

rdbg is free software under the [GNU General Public License](LICENSE), version 3 or any later version. It comes without any warranty.

As an additional permission under section 7 of that licence, you may link or combine rdbg with The Sleuth Kit and with the libraries that Espressif provides for its chips, and pass on the result. The licences of those libraries apply to them.

Fonts and code by others keep their own licences, which are next to them.
