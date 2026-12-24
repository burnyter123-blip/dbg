# rdbg

Lets the dbg-device app, and Claude in it, work on a client's machine (run
commands, keep shell sessions, read and move files, see the screen) without
installing anything there and without the client needing a network.

```
Client PC                     USB device             Phone or laptop
┌──────────────┐  USB serial  ┌────────┐  Bluetooth  ┌──────────────────┐
│ rdbg(.exe)   │ ◄══════════► │ dongle │ ◄═════════► │ app (hub, tools) │
│ agent        │              └────────┘             └──────────────────┘
└──────────────┘   ══ encrypted between agent and app
```

## Build

```sh
./build.sh
```

Needs the Rust targets `x86_64-pc-windows-gnu` and `x86_64-unknown-linux-musl`
(`rustup target add ...`) plus a C compiler for each: `mingw-w64` and
`musl-tools` on Debian/Ubuntu, `mingw64-gcc`, `mingw64-winpthreads-static` and
`musl-gcc` on Fedora. `rdbg-wayland` is built with `cargo-zigbuild` and
[zig](https://ziglang.org). Output in `dist/`:

| File | Where it runs |
|---|---|
| `rdbg.exe` | Windows client (10 or newer, 64-bit). Single file, no installation. |
| `rdbg` | Linux client (x86-64). Fully static, runs on any distribution. |
| `rdbg-wayland` | Linux client with a Wayland desktop, next to `rdbg`. Lets it see the screen: as root directly, otherwise after the desktop has asked the user. |

## Use

The dongle carries the agent on its drive, and the app starts it there (see
[ARCHITECTURE.md](../ARCHITECTURE.md)). By hand: start `rdbg.exe`, or
`sh rdbg.sh` on Linux, from the drive.

The agent finds the serial port of the device by its USB id (Espressif,
`303a:xxxx`). `rdbg --serial /dev/ttyACM0` (or `COM3`) names the port. On Linux,
opening the port needs root or the `dialout` group. The agent quits when the
device is unplugged.

Administrator rights: on Windows click **Restart as administrator** in the
window; on Linux start it with `sudo`. Claude sees whether the agent is elevated.

Closing the window (Ctrl+C on Linux) ends the session and kills everything the
agent started. The agent writes nothing to disk on its own.

The window on Windows follows Fluent 2: `gui/mod.rs` is made of ordinary Windows
controls, and `gui/paint.rs` draws them with Direct2D in the colours of the user.

## Tools

The app adds its own for the device and the screen to these:

| Tool | Purpose |
|---|---|
| `list_clients` | the connected client: OS, user, elevation, shells, session code |
| `run_command` | one command in PowerShell, cmd, bash or sh: output and exit code |
| `session_open`, `session_send`, `session_read`, `session_close` | persistent shell in a real terminal |
| `file_read`, `file_write`, `file_edit` | text files |
| `file_list`, `file_stat`, `file_delete`, `file_mkdir`, `file_move` | file management |
| `upload`, `download` | whole files between the app's machine and the client, SHA-256 verified |

## Security

The connection is encrypted (Noise NN) but **not authenticated**: whoever holds
the paired app and the dongle is trusted. The agent window and the app show the
same four-byte **session code**; they differ if someone sits in between.

## Layout

- `crates/rdbg-proto` — messages and encrypted framing
- `crates/rdbg-agent` — the client program (`rdbg`)
- `crates/rdbg-screen` — live picture of the screen for slow links
- `crates/rdbg-wayland` — helper of the agent for screens of Wayland desktops
- `crates/rdbg-app-core` — the library in the app: talks to the device and the
  agent, offers the tools, and serves them over MCP on the desktop

`cargo test` also runs a real agent on this computer, behind an in-process pipe, a
pseudo terminal and a simulated device. The screen test needs `Xvfb` and
`xsetroot`.
