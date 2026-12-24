# dbg-device — Architecture

A plug-in USB device that lets a technician service a remote computer (run
commands, manage shell sessions, read/write files, and drive raw keyboard/mouse
input) from a phone or laptop app, without configuring any network on the
serviced machine.

It replaces the existing `rdbg` tool's slow setup (a USB-Ethernet LAN link with
hand-assigned IP addresses that takes ~20 minutes to bring up). You plug in one
small device instead.

---

## 1. Purpose and authorized use

This is an **attended remote-administration and diagnostics tool for IT
support**. The operator physically services computers they **own or are
explicitly authorized to maintain** (their own fleet, or a client's machine
during a support engagement with the owner present).

The design is **overt, consented, and attended**:

- The operator is physically present and plugs the device in themselves.
- The device has a **status screen and LED**; it does not hide its presence.
- The agent is launched by **typing a command the operator initiates**. Any
  administrator / UAC elevation prompt is **accepted by the operator or the
  machine's owner** — the tool never suppresses or bypasses those prompts.
- It **installs nothing and leaves no files**: the agent runs from the device's
  own removable drive and exits when unplugged. This is for **cleanliness**
  (not leaving software on a serviced machine), **not concealment**.

Comparable in purpose to PiKVM / TinyPilot, commercial KVM-over-IP, and attended
remote-support software.

**Out of scope by design** (do not build): covert or persistent implants,
anything to gain access without authorization, detection/EDR/antivirus evasion,
anti-forensic behavior, hiding from the user, or data exfiltration. The
no-footprint property is a convenience for the operator, never a stealth
feature.

---

## 2. The three actors

```
   SERVICED PC                 DEVICE (ESP32-S3)              OPERATOR'S PHONE / LAPTOP
┌────────────────┐          ┌────────────────────┐          ┌──────────────────────────┐
│  AGENT         │          │  CONTROL PLANE      │          │  APP (Flutter, Linux +   │
│  runs commands,│          │  (smart firmware):  │◄──BLE───►│  Android)                │
│  shells, files │          │  HID, MSC, OS mode, │  control │   ├─ internal API        │
│                │          │  LCD/LED            │  channel │   ├─ MCP server (tools)  │
│                │◄─USB-CDC─┤  DATA PLANE         │◄──BLE───►│   └─ embedded AI /       │
│                │   data   │  (dumb byte pipe)   │   data   │      external Claude     │
└────────────────┘          └────────────────────┘   pipe   └──────────────────────────┘
        ▲ reused rdbg agent        ▲ never parses the data stream       ▲ the controller
```

- **Agent** (serviced PC): the reused `rdbg` agent — the thing that actually
  does the work. Runs from the device's virtual drive, exits on unplug.
- **Device** (ESP32-S3 dongle): a USB composite device plus BLE. A **dumb pipe**
  for the agent's data stream; **smart** only for HID / mass-storage / bootstrap.
- **App** (operator's phone/laptop): the controller. Holds the UI, the MCP tool
  server, and (optionally) an embedded AI.

---

## 3. Hardware

**LILYGO T-Dongle-S3** (purchased). A USB Type-A stick with a translucent case.

| Spec | Value |
|---|---|
| SoC | ESP32-S3 (Xtensa LX7 dual-core, Wi-Fi b/g/n + Bluetooth 5 LE) |
| Flash | 16 MB (Quad-SPI) |
| SRAM | 512 KB |
| PSRAM | **None** (the base model) |
| USB | **Type-A plug on the S3's native USB-OTG** (TinyUSB) — plugs straight into the serviced PC |
| Display | 0.96" ST7735 SPI color LCD, 160×80 |
| LED | APA102 RGB ×1 |
| Storage | microSD (TF) slot on SDMMC pins |
| Button | BOOT (GPIO0) — firmware flashing (held while plugging in); while running: allow pairing for 60 s; held for 10 s: forget all paired devices |

Key pins: SDMMC D0 GPIO14, D1 GPIO17, D2 GPIO21, D3 GPIO18, CLK GPIO12, CMD
GPIO16; RGB DIN GPIO40 / CLK GPIO39; Button GPIO0. Native USB on GPIO19/20.

**Constraints that drive the design:**

- **No PSRAM + 512 KB SRAM** → the device must **stream, never buffer large
  payloads**, and must **not** host heavy logic (no MCP server, no big session
  buffers on the MCU).
- **USB Full-Speed only (~1 MB/s ceiling)** on the serviced-PC link.
- Flashing uses the native USB (hold BOOT while plugging into the dev machine).
  This is a dev-time concern only; at runtime the device presents the TinyUSB
  composite.

> The classic ESP32 the operator first tried uses a CH340 UART bridge and has
> **no USB device peripheral** — it cannot do this. S2 lacks Bluetooth; C3's USB
> is a fixed serial/JTAG. **ESP32-S3 is required.** A future second unit should
> be a **T-Dongle-S3 Plus** (8 MB PSRAM) for headroom.

---

## 4. The device: two planes

### 4.1 Data plane — a dumb pipe

Forwards bytes between the **USB-CDC** interface (to the agent) and a **BLE
characteristic** (to the app). It never parses or interprets this stream. The
agent and the app run the existing `rdbg` encrypted protocol **end-to-end
through the device**, so the device only ever sees ciphertext and holds no keys.

### 4.2 Control / bootstrap plane — smart, local firmware

The small amount of genuine on-device intelligence:

- **HID keyboard + mouse** — an out-of-band input channel. Works when there is
  no agent, before login, and in BIOS / boot menus. Two uses:
  - **Payloads**: keystroke sequences that the app sends, to launch the agent
    (see §8) or as part of an action. The device keeps none of its own.
  - **Live HID injection**: the app sends "type / move / click"; the device
    emits HID reports. Useful on machines with broken keyboard/mouse.
- **Mass storage (MSC)** — a virtual drive backed by the microSD, holding the
  agent binaries (and later a rescue image). Lets the agent run with no download.
- **OS mode** (Windows / Linux) and **keyboard layout** (DE default, US
  alternate) — selects which start command and scancode table to use.
- **LCD + RGB LED** — status: mode, agent connected, BLE link, activity.

### 4.3 BLE channels

Two logical channels, multiplexed (two GATT characteristics, or a one-byte
channel tag):

1. **Control channel** — request/response + events (the "simple API", §6).
2. **Data channel** — the opaque, end-to-end-encrypted agent↔app byte pipe.

### 4.4 microSD layout (editable without reflashing)

- Agent binaries: `rdbg.exe` (Windows) and `rdbg-linux.com` (Linux, static).
  Linux desktops mount FAT drives so that only `.exe`, `.com` and `.bat` files
  can be started, hence the name. `rdbg.sh` opens a terminal and starts it.
- `rdbg-wayland.com`: helper of the Linux agent that sees the screen on Wayland
  desktops (§5.1).
- Layout tables (so keyboard layouts are edited as files, not baked into
  firmware).
- `images/rescue.img`, a small Linux to start the PC from (see *Boot mode*), and
  `tools/`, the operator's own programs for it.

---

## 5. The agent (serviced PC) — reused from rdbg

Reuse the existing `rdbg` agent almost entirely: command exec, PTY shell
sessions, filesystem operations, system info, elevation detection, process-tree
kill, the Windows agent window. This is the hard, tested, cross-platform part and
its job does not change.

**Changes:**

- Make the connection transport **generic over any byte stream** (`AsyncRead +
  AsyncWrite`). The `rdbg-proto` Noise handshake and framing are already
  transport-agnostic, so this is small.
- Add a **serial transport**: enumerate serial ports, pick the device by USB
  **VID/PID** (Espressif `303a:xxxx`), open the CDC port, run the existing serve
  loop over it. No address typing, no discovery.
- **Delete** UDP discovery (there is no network).

The agent keeps speaking `rdbg-proto` `Request`/`Response`. The MCP translation
happens in the app, not the agent (see §7).

### 5.1 The screen

The agent can take screenshots, send a live view and place the pointer.

- **The person at the PC always knows.** The agent window (on Linux its terminal)
  says while the screen is being watched, and logs every screenshot.
- **Live view** (`rdbg-screen`): the picture is split into tiles of 32 pixels and
  only changed ones are sent, as one headerless JPEG per update. The frame rate
  has priority: when much changes, tiles come coarse (down to 1/8 of the
  resolution), and sharpen once they stand still. The app confirms every update.
  From that the agent learns the speed of the link and never sends more than it
  carries, so commands and typing keep their short delay.
- **Windows**: GDI. UAC prompts and the lock screen are on a desktop that programs
  may not see. The agent leaves that alone and reports the screen as hidden; the
  person at the PC answers the prompt.
- **Linux, X11**: the X server gives the pixels.
- **Linux, Wayland**: `rdbg-wayland` asks through the desktop portal. The desktop
  shows its own dialog, in which the person at the PC allows it and picks the
  screen. The answer holds until the agent disconnects, and the desktop shows for
  that long that the screen is shared.
- **Linux, Wayland, as root**: `rdbg-wayland --root` reads the images that the
  kernel puts on the monitors (DRM/KMS), as Sunshine does. The graphics card
  joins the desktop, videos and the cursor into one picture; without a real
  driver the processor does it. This needs no dialog, shows all monitors, and
  works with every desktop and on the login screen. Whoever is at the PC agreed
  by starting the agent as root, and its window says when somebody is watching.
- **Clicking**: the agent places the pointer, the device's USB mouse presses the
  button. Programs cannot tell it from a normal mouse, and it works in windows
  with administrator rights. On Wayland no program may place the pointer, so the
  device does that too, with the absolute `pointer` of `inject_hid`.

---

## 6. The simple API (app ↔ device control channel)

The app drives everything through this. (The button only allows pairing and forgets paired devices.)

| Call | Purpose |
|---|---|
| `get_status` | OS mode, agent connected?, mounted MSC image, firmware version |
| `set_mode(os)` | Windows / Linux |
| `set_layout(layout)` | DE / US |
| `fire_payload(steps)` | type keystrokes that the app sends, via HID |
| `inject_hid(keys \| mouse)` | live keyboard/mouse during a session |
| `set_msc_image(agent \| rescue \| …)` | choose which virtual drive to present |
| **events** | `agent_connected` / `agent_disconnected`, `mode_changed` |

Plus the **data channel**: an opaque byte pipe carrying the encrypted agent↔app
stream. The device does not look inside it.

### 6.1 BLE wire format (firmware and app must match this)

GATT service `7d1a0001-5c3e-4b8a-9f21-64b7e0d5a310`, advertised as `rdbg-XXXX`
(last two bytes of the MAC). Every characteristic requires an encrypted
link to a **paired** (bonded) device: LE Secure Connections, without a code. The
dongle accepts a new device only while it knows none, and for 60 seconds after
its button (GPIO0) was pressed; the LCD then shows "Pair:" before its name. At any
other time it refuses to pair. Holding the button for 10 seconds, with a countdown
on the LCD, disconnects the app and forgets all paired devices, for example
after a phone was lost. The next device to connect can then pair. Without a code, an attacker within range who is
active at the very moment of pairing could get in between; later connections
are protected by the keys of that pairing.

| Characteristic | UUID (same tail) | Properties | Content |
|---|---|---|---|
| control | `7d1a0002-…` | write, notify | messages, see below |
| data in (app → agent) | `7d1a0003-…` | write **without** response | raw bytes |
| data out (agent → app) | `7d1a0004-…` | notify | raw bytes |

One app at a time. MTU: request 517. Writes and notifications carry at most 495
bytes, which fill two radio packets.

Flow control of *data in*: the event `{"event":"data_limit","bytes":N}` says how
many bytes the app may have written in total since it connected, including those
the device discards. The first one comes after the app subscribed to *data out*,
the next ones as the agent reads. The device ends the connection of an app that
writes more. *data out* needs none: a notification waits in the device until the
radio takes it.

Measured with a Realtek RTL8761BU adapter on Linux: 60 KB/s from the agent and 25 KB/s
to it. That adapter sends at most 8 packets of 27 bytes at a time, so the device
asks for the shortest connection interval, 7.5 ms. More Bluetooth buffers in the
device do not make *data out* faster.

**Control messages**: `u16 BE length | UTF-8 JSON` (at most 4096 bytes of JSON),
split over as many writes / notifications as the MTU needs, in both directions.

- Request `{"id":1,"method":"set_mode","params":{"os":"linux"}}`
- Reply `{"id":1,"result":{…}}` or `{"id":1,"error":"text"}`
- Event `{"event":"agent_connected"}`

| Method | Params | Result |
|---|---|---|
| `get_status` | – | `{"os","layout","agent_connected","msc_image","firmware","sd_present"}` |
| `set_mode` | `{"os":"windows"\|"linux"}` | `{}` |
| `set_layout` | `{"layout":"de"\|"us"}` | `{}` |
| `fire_payload` | `{"steps":[…]}`, 1 to 32 of `{"keys":["win","r"]}`, `{"text":"…"}`, `{"delay":500}` | `{}` once typed |
| `inject_hid` | one of `{"text":"…"}`, `{"keys":["ctrl","alt","delete"]}` (a chord), `{"mouse":{"dx","dy","wheel","buttons"}}`, `{"pointer":{"x","y","wheel","buttons"}}` | `{}` |
| `set_msc_image` | `{"image":"agent"\|"none"\|name}` | `{}` |

Events: `agent_connected`, `agent_disconnected`, `mode_changed` (`os`, `layout`).
`agent_connected` means the agent has the CDC port open (DTR set).

Details both sides rely on:

- `id` is an integer from 0 to 2^31-1. An unreadable request is answered with
  `"id":null` and an error; a bad length prefix ends the connection.
- One write carries at most min(MTU - 3, 512) bytes; long (prepared) writes are
  refused. An agent that does not read does not hold up control writes.
- Subscriptions are not remembered: the app subscribes after every connect,
  control first. `agent_connected` / `agent_disconnected` then always arrive
  before the data of the session they announce.
- Mouse and pointer `buttons` is a bitmask (1 left, 2 right, 4 middle), held until
  the next mouse or pointer request or disconnect. Missing fields count as 0, but
  a pointer needs `x` and `y`.
- Pointer `x` and `y` go from 0 to 32767 over the whole desktop.
- Text and payloads are refused while Caps Lock is on at the PC.
- A payload is checked as a whole before the first key is pressed. Nothing may
  follow Ctrl+Shift+Enter, which asks for administrator rights: the person at the
  PC answers. The app sends longer sequences in parts.
- A named drive image is `images/NAME.img` on the card and turns the boot mode on.

**Link reset.** A serial line does not tell the agent that the app came or went.
Whenever the app subscribes to *data out* or goes away, the device empties its
buffers and, while DTR is set, sends zero bytes to the agent until DTR drops (at
most 65537, in paced bursts, so a reset can take a few seconds). A zero length or a zero-filled frame fails decryption, so the agent
ends its session, reopens the port after a second and starts a new handshake.
While no app is subscribed, bytes from the agent are discarded. Buffers are also
emptied whenever DTR changes. A leftover packet can cause one extra
`agent_disconnected` / `agent_connected` pair.

**Boot mode.** With a named image the device reconnects as `303a:4008`, only a
drive and a keyboard, which is what a BIOS can handle. The image is remembered in
NVS, because many PCs cut the power when they restart. The mode ends when the PC
ejects the drive or the app sets `agent`: the device reconnects as usual.
`rescue.img` (built by `rescue/build.sh`) is a Debian that loads into memory,
ejects the drive, and starts the agent as root. UEFI with Secure Boot and BIOS;
none of the PC's disks is mounted or assembled. GRUB shows still pictures while it
loads the kernel, and `splash` (in the initramfs, `rescue/splash/`) draws the same
screen from there on, with the size of the copy in memory as its progress; Esc
shows messages instead. Alt+F2 has a menu of tools that only read (`rescue`, also
`rescue health` and so on for the app and Claude). It loads about 115 MB, two minutes
at the 1 MB/s that USB full speed allows; a USB hub shared with other slow devices
can take 40 % off that. The firmware reads the card one piece ahead, because the
card and the cable would otherwise wait for each other. A piece must stay below
8 KiB: the USB controller counts at most 127 packets per transfer and hangs beyond. Images are read-only and smaller than 4 GiB (FAT32), so systems that
write to their drive, such as Tails, do not run.

**USB identity**: `303a:4007`, composite CDC + MSC + HID. The microSD is presented
**read-only**, so the serviced PC cannot change it and the firmware can read it at
the same time. Volume label `RDBG`.

---

## 7. The app (controller) — where MCP lives

Cross-platform app (tentatively **Flutter**, Linux + Android). Layering:

```
          ┌───────────────── App (Linux & Android) ──────────────────┐
 embedded │  AI SDK ──► MCP SERVER (the single tool layer) ──► internal│──BLE──► Device ──► Agent
 AI       │                 ▲                                   API    │
          │  (Linux only)   └── localhost HTTP ◄── external Claude Code │
          └───────────────────────────────────────────────────────────┘
```

- **MCP server = the one place tools are defined.** It sits on the app's
  internal API (control + data pipe). It is a *component inside the app*, not a
  service you host.
- **Transport differs per platform, the server does not:**
  - **Linux**: exposed **in-process** (for the embedded AI) **and** over
    **localhost HTTP** (so external Claude Code connects by URL —
    `claude mcp add --transport http …`). No stdio process spawned by Claude
    Code → the old auto-start / multi-instance problem is gone.
  - **Android**: **in-process only** (for the embedded AI via an AI SDK). It does
    not bind an HTTP port — nothing external dials into a phone.
- Tools are defined **once** and consumed by the embedded AI (both platforms)
  and external Claude (Linux). No duplicate tool schemas.
- This **replaces** the old `rdbg-hub` stdio MCP server entirely.

> Flutter caveat (deferred): the official AI SDKs are TS/Python, not Dart, so the
> on-device AI is likely "call the Messages API over HTTP from Dart + run the
> tool-use loop against the in-process MCP server," rather than a drop-in SDK.

### 7.1 MCP tool surface (initial)

From the agent: `run_command`; `session_open/send/read/close`;
`file_read/write/edit/list/stat/delete/mkdir/move`; `upload/download`; client
status. Optionally expose device-control as tools too: `inject_hid`,
`fire_payload`, `set_mode` — so an AI can drive a machine with broken input or
sit in a boot menu.

`screenshot` and `pointer` let the AI see the screen and click in it. The core
refuses both, for the embedded AI and external Claude alike, until the operator
allows them in the app's settings; they are **off by default**, because everything
visible on the screen then goes to the Claude API. Coordinates are pixels of the
last screenshot. Elevation prompts stay with the human at the machine.

---

## 8. Bootstrap sequences

The start commands are part of the app (`rdbg-app-core/payloads`). The operator
picks one and the app sends its steps with `fire_payload`. The device types, via HID (scancodes mapped through the selected layout — **DE default**):

- **Windows**: `Win+R` → a one-liner (in a visible window) that locates the
  removable drive by volume label and runs `rdbg.exe` from it. With `--admin`
  the agent asks for administrator rights first; UAC is accepted by the
  operator/owner. If they decline, it runs without these rights.
- **Linux (GNOME / KDE / Cinnamon)**: `Alt+F2` run dialog → a command that finds
  the auto-mounted drive and execs `rdbg`. Other desktops use selectable payload
  profiles. (No headless/TTY targets in scope — desktop auto-mount is assumed.)

The agent then auto-detects the CDC port by VID/PID and connects over the data
pipe. On unplug, the drive and serial port vanish and the agent exits.

**Keyboard-layout note:** HID sends scancodes that the OS maps through the active
layout. A US-oriented payload mistypes on a German layout. Start commands are kept
short and the layout tables (DE default, US alternate) live on the SD card.

---

## 9. Security model

- **Data pipe (app ↔ agent):** the existing `rdbg` Noise encryption runs
  **end-to-end** through the device. The device sees only ciphertext.
- **Control channel (app ↔ device):** secured by **BLE bonding**; a new
  device needs the button on the dongle, except for the first one. This channel can trigger HID, so the device must only accept control
  commands from a bonded, authenticated app.
- The operator accepts all elevation prompts; the tool never suppresses them.

---

## 10. Performance expectations

- Serviced-PC link (USB-CDC, Full-Speed): **~1 MB/s ceiling**.
- BLE: **~100–200 Kbps**, up to ~1 Mbps tuned (2M PHY / DLE).
- Live view at 100 Kbps: 7–9 pictures per second. A whole 1280 x 720 screen is
  legible about 5 seconds after it stops moving, a screenshot takes as long.
- Great for shells, control, and small files. **Large transfers are slow** —
  and that's fine: for big files the operator uses a USB stick or a direct
  download on the serviced machine. Do **not** over-invest in bulk transfer
  over BLE.

---

## 11. Future / out of current scope

- **Wi-Fi STA fast lane**: when a usable network is present, the device joins it
  as a station (not an AP) and serves the data pipe over the LAN for higher
  throughput. (A Wi-Fi **AP** is rejected: joining it steals the operator's
  Wi-Fi, and the laptop running Claude Code needs its internet.)
- **Physical button** use-cases (deferred).
- **PSRAM board** (T-Dongle-S3 Plus) for headroom.

---

## 12. Roadmap

- **Phase 0 — software, no hardware.** Make the agent transport generic; add a
  serial mode; prove agent↔controller over a local PTY/pipe.
- **Phase 1 — device firmware.** USB composite (HID + MSC + CDC) + BLE; dumb data
  pipe + control channel; prove agent↔BLE↔app.
- **Phase 2 — bootstrap.** HID payloads (Win+R, Alt+F2) from the app; MSC serving the
  agent; `fire_payload` from the app; DE layout; LCD status.
- **Phase 3 — the app.** Flutter UI + internal API + MCP server (Linux HTTP +
  in-process; Android in-process) + embedded AI; live HID.
- **Later** — Wi-Fi STA fast lane, button, PSRAM board.

## 13. What we reuse from rdbg

- `rdbg-proto` messages + Noise + framing — reused as-is (end-to-end over the
  pipe).
- Agent exec / PTY / fs / sysinfo / elevation / process-tree kill — reused; only
  the transport changes.
- `rdbg-hub`: only its library is left. The program (stdio MCP, TCP listener,
  download page, autonet) is **replaced**:
  the tool surface moves into the app's MCP server; the device replaces the
  listener and download page.
