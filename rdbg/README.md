# rdbg — Remote Debug

Lets Claude Code on your laptop work on a client's machine (run commands, keep
shell sessions, read and move files) without installing anything there and
without the client needing internet.

```
Client PC                          Your laptop
┌──────────────┐  UDP discovery   ┌────────────────────┐  stdio MCP  ┌─────────────┐
│ rdbg(.exe)   │ ───────────────► │ rdbg-hub           │ ◄─────────► │ Claude Code │
│ agent        │ ◄═ TCP, encrypted│ listener + MCP     │             └─────────────┘
└──────────────┘                  └────────────────────┘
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
| `rdbg-hub` | Your laptop. Started by Claude Code as an MCP server. Contains the two agents for its download page. |

## Setup on the laptop (once)

```sh
sudo install -m 755 dist/rdbg-hub /usr/local/bin/rdbg-hub
claude mcp add --scope user rdbg -- /usr/local/bin/rdbg-hub
sudo ufw allow 47600        # TCP and UDP; only if a firewall blocks it
```

**Direct LAN cable.** While the hub runs, it watches the laptop's LAN ports
through NetworkManager. A port that has a cable but gets no DHCP address
within 12 seconds is switched to the `rdbg-direct` profile (created on first
use, no password needed). The laptop is then always `169.254.47.1`, in the
range a client without DHCP assigns itself. A client with a fixed address
(say `192.168.100.35`) is noticed when it first contacts the laptop and gets
a route over the cable, so it works the same way. Unplugging the
cable or closing the hub gives the port back to its normal profile. Turn this
off with `rdbg-hub --no-autonet` or `RDBG_NO_AUTONET=1`.

The hub listens on port 47600 (TCP and UDP) while a Claude Code session with
this MCP server is open. Only one hub can run at a time; a second Claude Code
session reports that the port is taken.

## Use

1. Connect both machines to the same network. Any of these works:
   - your laptop's Wi-Fi hotspot,
   - a LAN cable directly between the two machines (no configuration needed:
     discovery uses IPv6 link-local addresses, which exist without DHCP),
   - a USB network adapter, or the client's existing network.
2. Get `rdbg.exe` (or `rdbg`) onto the client and start it. Either open the
   hub's download page in the client's browser (see below) or copy the file
   over, e.g. on a USB stick. It finds the laptop by itself. If the network
   blocks broadcast, type the laptop's IP address into the window, or pass
   it: `rdbg 192.168.1.5`.
3. In Claude Code, ask for what you need. Claude starts with `list_clients`.

**Download page.** While the hub runs, it serves the agents over HTTP on its
own port: `http://<laptop address>:47600/`. On a direct cable that is always
`http://169.254.47.1:47600/`; on other networks `list_clients` shows the
address while no client is connected. Windows needs up to a minute after the
cable is plugged in before it gives itself an address. A downloaded `rdbg.exe`
is unsigned, so Windows asks once ("More info", then "Run anyway"). On Linux
without a browser: `curl -O http://169.254.47.1:47600/rdbg && chmod +x rdbg && ./rdbg`.

Administrator rights: on Windows click **Restart as administrator** in the
window; on Linux start it with `sudo ./rdbg`. Claude sees whether the agent is
elevated.

**USB device instead of a network.** `rdbg --serial` talks to the hub side
through the serial port of the plugged-in USB device, found by its USB id
(Espressif, `303a:xxxx`). `rdbg --serial /dev/ttyACM0` (or `COM3`) names the
port. The same encrypted protocol runs over it. The agent quits when the device
is unplugged. On Linux, opening the port needs root or the `dialout` group.
`rdbg-hub` itself only listens on the network; a program that has the other end
of the byte stream passes it to `Hub::serve`.

Closing the window (Ctrl+C on Linux) ends the session and kills everything the
agent started. The agent writes nothing to disk on its own.

## Tools

| Tool | Purpose |
|---|---|
| `list_clients` | connected machines: OS, user, elevation, shells, session code |
| `run_command` | one command in PowerShell, cmd, bash or sh: output and exit code |
| `session_open`, `session_send`, `session_read`, `session_close` | persistent shell in a real terminal |
| `file_read`, `file_write`, `file_edit` | text files |
| `file_list`, `file_stat`, `file_delete`, `file_mkdir`, `file_move` | file management |
| `upload`, `download` | whole files between laptop and client, SHA-256 verified |

## Security

The connection is encrypted (Noise NN) but **not authenticated**: the agent
connects to the first hub that answers, and the hub accepts every agent. Use it
on your own hotspot or a direct cable. On a network you don't control, compare
the four-byte **session code** in the agent window with the one shown by
`list_clients`; they differ if someone sits in between. The download page is
plain HTTP and open to everyone on the network; it hands out the agent
programs and nothing else.

## Layout

- `crates/rdbg-proto` — messages, encrypted framing, discovery format
- `crates/rdbg-agent` — the client program (`rdbg`)
- `crates/rdbg-screen` — live picture of the screen for slow links
- `crates/rdbg-wayland` — helper of the agent for screens of Wayland desktops
- `crates/rdbg-app-core` — the controlling side in the app for the USB device
- `crates/rdbg-hub` — listener, download page and MCP server (`rdbg-hub`)

`cargo test` runs the protocol tests and an end-to-end test that connects an
agent and a hub on localhost. `tests/over_stream.rs` does the same over an
in-process pipe and a pseudo terminal. A hub built with plain `cargo build` has no
agents in it; `build.sh` adds them with `--features embed-agents`.
