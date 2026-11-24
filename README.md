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
plus `mingw-w64` and `musl-tools`. Output in `dist/`:

| File | Where it runs |
|---|---|
| `rdbg.exe` | Windows client (10 or newer, 64-bit). Single file, no installation. |
| `rdbg` | Linux client (x86-64). Fully static, runs on any distribution. |
| `rdbg-hub` | Your laptop. Started by Claude Code as an MCP server. |

## Setup on the laptop (once)

```sh
claude mcp add rdbg -- /home/mathias/rdbg/dist/rdbg-hub
sudo ufw allow 47600        # TCP and UDP; only if a firewall is active
```

**Direct LAN cable.** While the hub runs, it watches the laptop's LAN ports
through NetworkManager. A port that has a cable but gets no DHCP address
within 12 seconds is switched to the `rdbg-direct` profile (self-assigned
addresses only; created on first use, no password needed). Unplugging the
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
2. Copy `rdbg.exe` (or `rdbg`) to the client, e.g. on a USB stick, and start it.
   It finds the laptop by itself. If the network blocks broadcast, type the
   laptop's IP address into the window, or pass it: `rdbg 192.168.1.5`.
3. In Claude Code, ask for what you need. Claude starts with `list_clients`.

Administrator rights: on Windows click **Restart as administrator** in the
window; on Linux start it with `sudo ./rdbg`. Claude sees whether the agent is
elevated.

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
`list_clients`; they differ if someone sits in between.

## Layout

- `crates/rdbg-proto` — messages, encrypted framing, discovery format
- `crates/rdbg-agent` — the client program (`rdbg`)
- `crates/rdbg-hub` — listener and MCP server (`rdbg-hub`)

`cargo test` runs the protocol tests and an end-to-end test that connects an
agent and a hub on localhost.
