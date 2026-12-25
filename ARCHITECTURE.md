# dbg-device — Architecture

A plug-in USB device that lets a technician service a remote computer (run
commands, manage shell sessions, read/write files, and drive raw keyboard/mouse
input) from a phone or laptop app, without configuring any network on the
serviced machine.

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
anti-forensic behavior, hiding from the user, credential harvesting, or data
exfiltration. The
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
        ▲ does the work            ▲ never parses the data stream       ▲ the controller
```

- **Agent** (serviced PC): runs commands, shells and file operations, and sees
  the screen. Starts from the device's virtual drive, exits on unplug.
- **Device** (ESP32-S3 dongle): a USB composite device plus BLE. A **dumb pipe**
  for the agent's data stream; **smart** only for HID / mass-storage / bootstrap.
- **App** (operator's phone/laptop): the controller. Holds the UI, the MCP tool
  server, and an embedded AI.

---

## 3. Hardware

Any ESP32-S3 board with native USB and at least 4 MB of flash. Display, LED and
card slot are optional; what is missing without a card is in §4.4. The board it
is made for is the **LILYGO T-Dongle-S3**, a USB Type-A stick with a translucent
case:

| Spec | Value |
|---|---|
| SoC | ESP32-S3 (Xtensa LX7 dual-core, Wi-Fi b/g/n + Bluetooth 5 LE) |
| Flash | 16 MB (Quad-SPI) |
| SRAM | 512 KB |
| PSRAM | **None** |
| USB | **Type-A plug on the S3's native USB-OTG** (TinyUSB) — plugs straight into the serviced PC |
| Display | 0.96" ST7735 SPI color LCD, 160×80 |
| LED | APA102 RGB ×1 |
| Storage | microSD (TF) slot on SDMMC pins |
| Button | BOOT (GPIO0) — firmware flashing (held while plugging in); while running: allow pairing for 60 s; held for 10 s: forget all paired devices |

Key pins: SDMMC D0 GPIO14, D1 GPIO17, D2 GPIO21, D3 GPIO18, CLK GPIO12, CMD
GPIO16; RGB DIN GPIO40 / CLK GPIO39; Button GPIO0. Native USB on GPIO19/20.

**Board configuration.** One binary runs on all boards. The web flasher writes a
JSON text (at most 2048 bytes, filled up with 0xFF) into the flash partition
`board` (data, subtype 0x40, 0x190000, 4 KB). Erased flash stands for the
T-Dongle-S3, which looks like this:

```json
{"name": "LILYGO T-Dongle-S3", "button": 0,
 "display": {"driver": "st7735", "width": 160, "height": 80, "offset_x": 1, "offset_y": 26,
             "swap_xy": true, "mirror_x": false, "mirror_y": true, "bgr": true, "invert": true,
             "clock_mhz": 40, "mosi": 3, "clk": 5, "cs": 4, "dc": 2, "reset": 1,
             "backlight": 38, "backlight_on": 0},
 "led": {"type": "apa102", "data": 40, "clock": 39},
 "sd": {"type": "sdmmc", "clk": 12, "cmd": 16, "d0": 14, "d1": 17, "d2": 21, "d3": 18}}
```

- `display`, `led` and `sd` may be `null`. All other keys are required, unknown
  ones are refused.
- `display.driver` is `st7735` or `st7789`, 160×80 to 320×320 pixels as seen after
  the rotation. The picture is always 160×80, enlarged by a whole number and
  centred. `cs`, `reset` and `backlight` may be -1.
- `led.type` is `apa102`, or `ws2812` without `clock`.
- `sd.type` is `sdmmc` (`d1` to `d3` all -1: one data line), or `spi` with `clk`,
  `mosi`, `miso` and `cs`.
- Allowed are GPIO 0–18, 21 and 33–48, each once. 19 and 20 are USB, 26–32 the flash.
- With a configuration it cannot use, the device drives none of these pins. It
  starts without display, LED and card and with BOOT as its button; USB and
  Bluetooth work, and `get_status` says what is wrong.
- The four bytes `CARD` at offset 3072 ask for the card setup (§4.5), once.

**Constraints that drive the design:**

- **512 KB SRAM, and no PSRAM on many boards** → the device must **stream, never
  buffer large payloads**, and must **not** host heavy logic (no MCP server, no
  big session buffers on the MCU).
- **USB Full-Speed only (~1 MB/s ceiling)** on the serviced-PC link.
- Flashing uses the native USB: hold BOOT while plugging it in.

---

## 4. The device: two planes

### 4.1 Data plane — a dumb pipe

Forwards bytes between the **USB-CDC** interface (to the agent) and a **BLE
characteristic** (to the app). It never parses or interprets this stream. The
agent and the app run an encrypted protocol **end-to-end through the device**,
so the device only ever sees ciphertext and holds no keys.

### 4.2 Control / bootstrap plane — smart, local firmware

The small amount of genuine on-device intelligence:

- **HID keyboard + mouse** — an out-of-band input channel. Works when there is
  no agent, before login, and in BIOS / boot menus. Two uses:
  - **Payloads**: keystroke sequences that the app sends, to launch the agent
    (see §8) or as part of an action. The device keeps none of its own.
  - **Live HID injection**: the app sends "type / move / click"; the device
    emits HID reports. Useful on machines with broken keyboard/mouse.
- **Mass storage (MSC)** — a virtual drive backed by the microSD, holding the
  agent binaries, or a rescue system to start the PC from. Lets the agent run
  with no download.
- **OS mode** (Windows / Linux) and **keyboard layout** (DE default, US
  alternate) — selects which start command and scancode table to use.
- **LCD + RGB LED** — status: mode, agent connected, BLE link, activity.

### 4.3 BLE channels

1. **Control channel** — request/response + events (§6).
2. **Data channel** — the opaque, end-to-end-encrypted agent↔app byte pipe.

### 4.4 microSD layout (editable without reflashing)

On a board without a card slot the PC sees an empty drive. The device then has no
layout tables either: it presses keys and moves the mouse, but refuses text.

- Agent binaries: `rdbg.exe` (Windows) and `rdbg-linux.com` (Linux, static).
  Linux desktops mount FAT drives so that only `.exe`, `.com` and `.bat` files
  can be started, hence the name. `rdbg.sh` opens a terminal and starts it.
- `rdbg-wayland.com`: helper of the Linux agent that sees the screen on Wayland
  desktops (§5.1).
- Layout tables (so keyboard layouts are edited as files, not baked into
  firmware).
- `images/rescue.img`, a small Linux to start the PC from (see *Boot mode*), and
  `tools/`, the operator's own programs for it.

### 4.5 Card setup

The web flasher also fills the SD card. After flashing it leaves a request in the
partition `board`. The device clears it before anything else, by programming
zeros, and then starts in card setup instead of its normal operation: no
Bluetooth, keyboard, mouse or drive, only a serial port (`303a:4012`, "rdbg card
setup"). The screen shows every step. It ends with `finish` or with unplugging,
and the next start is a normal one. If the request cannot be cleared, there is no
card setup.

Both sides send `u16 BE length | UTF-8 JSON`, at most 1024 bytes of JSON, with
requests, replies and events as in §6.1:

| Method | Params | Result |
|---|---|---|
| `info` | – | `{"firmware","board","card","size","free"}`, `card` is `none`, `unreadable` (no FAT32) or `ready`; `"board_problem"` as in `get_status` |
| `format` | – | `{}`; one MBR partition, FAT32, label `RDBG`, for cards from 64 MB |
| `hash` | `{"path"}` | `{"size","sha256"}`, or `{"size":null}` without such a file |
| `write` | `{"path","size","sha256"}` | `{}`, then the browser sends `size` raw bytes |
| `finish` | – | `{}`, then the device restarts |

Events: `progress` (`bytes`), and after a `write` either `written` (`path`) or
`failed` (`error`). New content goes into `rdbg-setup.tmp`, is read back, and only
replaces the old file if its SHA-256 is right. Closing the port ends whatever
runs and deletes that file; opening it is a fresh start.

---

## 5. The agent (serviced PC)

Runs commands and shells in a PTY, reads and writes files, reports system
information and whether it has administrator rights, and stops whole process
trees. On Windows it has a window, on Linux it uses its terminal; both show what
is done on the PC.

It finds the device by its USB id, opens the serial port, and serves the
`rdbg-proto` messages (`Request` / `Response`) in Noise-encrypted frames over it.
MCP exists only in the app (§7).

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

## 6. The control channel (app ↔ device)

The app drives everything through this. The button only allows pairing and
forgets paired devices.

| Call | Purpose |
|---|---|
| `get_status` | OS mode, layout, agent connected?, drive image, firmware version, SD card present?, board |
| `set_mode(os)` | Windows / Linux |
| `set_layout(layout)` | DE / US |
| `fire_payload(steps)` | type keystrokes that the app sends, via HID |
| `inject_hid(keys \| mouse)` | live keyboard/mouse during a session |
| `set_msc_image(agent \| rescue \| …)` | choose which virtual drive to present |
| **events** | `agent_connected` / `agent_disconnected`, `mode_changed`, `data_limit` |

### 6.1 BLE wire format (firmware and app must match this)

GATT service `7d1a0001-5c3e-4b8a-9f21-64b7e0d5a310`, advertised as `rdbg-XXXX`
(last two bytes of the MAC). Every characteristic requires an encrypted link to
a **paired** (bonded) device: LE Secure Connections, without a code. The dongle
accepts a new device only while it knows none, and for 60 seconds after its
button was pressed; the LCD then shows "Pair:" before its name. At any
other time it refuses to pair. Holding the button for 10 seconds, with a
countdown on the LCD, disconnects the app and forgets all paired devices, for
example after a phone was lost. The next device to connect can then pair.
Without a code, an attacker within range who is active at the very moment of
pairing could get in between; later connections are protected by the keys of
that pairing.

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
| `get_status` | – | `{"os","layout","agent_connected","msc_image","firmware","sd_present","board"}`, and `"board_problem"` if the board configuration cannot be used (§3) |
| `set_mode` | `{"os":"windows"\|"linux"}` | `{}` |
| `set_layout` | `{"layout":"de"\|"us"}` | `{}` |
| `fire_payload` | `{"steps":[…]}`, 1 to 32 of `{"keys":["win","r"]}`, `{"text":"…"}`, `{"delay":500}` | `{}` once typed |
| `inject_hid` | one of `{"text":"…"}`, `{"keys":["ctrl","alt","delete"]}` (a chord), `{"mouse":{"dx","dy","wheel","buttons"}}`, `{"pointer":{"x","y","wheel","buttons"}}` | `{}` |
| `set_msc_image` | `{"image":"agent"\|"none"\|name}` | `{}` |

Events: `agent_connected`, `agent_disconnected`, `mode_changed` (`os`, `layout`),
`data_limit` (see above).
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
most 65537, in paced bursts, so a reset can take a few seconds). A zero length
or a zero-filled frame fails decryption, so the agent ends its session, reopens
the port after a second and starts a new handshake. While no app is subscribed,
bytes from the agent are discarded. Buffers are also emptied whenever DTR
changes. A leftover packet can cause one extra `agent_disconnected` /
`agent_connected` pair.

**Boot mode.** With a named image the device reconnects as `303a:4008`, only a
drive and a keyboard, which is what a BIOS can handle. The image is remembered
in NVS, because many PCs cut the power when they restart. The mode ends when the
PC ejects the drive or the app sets `agent`: the device reconnects as usual.
`rescue.img` (built by `rescue/build.sh`) is a Debian that loads into memory,
ejects the drive, and starts the agent as root. UEFI with Secure Boot and BIOS;
none of the PC's disks is mounted or assembled. GRUB shows still pictures while
it loads the kernel, and `splash` (in the initramfs, `rescue/splash/`) draws the
same screen from there on, with the size of the copy in memory as its progress;
Esc shows messages instead. Then `interface` (`rescue/interface/`, on Alt+F1)
takes over: checks of the PC, copying files (`rescue-files`, `rescue/copy/`),
crashes of Windows, cloning a disk (`rescue-clone`), and the repair of a boot
loader (`rescue-repair`). The last two write to a disk, after a question. It shares its drawing
code with `splash` (`rescue/drawing/`) and shows what the agent writes to
`/run/rdbg.log`; without a frame buffer that log is shown as text. Alt+F2 has a
menu of tools that only read (`rescue`, also `rescue health` and so on for
people and Claude).

The interface and the app show the same modules and know none of them by
themselves: `rescue modules` lists them with their names, icons and texts, from
`/usr/local/share/rescue/modules`. A new check is a line there and a function in
`rescue`. What takes time is a job of `rescue-job` (`rescue/job/`), which belongs
to neither client: both start it, `rescue-job follow` tells both the same state
and output, and it goes on in a scope of systemd of its own when the interface or
the agent ends. Its state is in `/run/rescue/jobs`. Copies, clones and
repairs exclude each other, and a repair cannot be stopped. Lines for programs have tabs between their fields, with `\\`, `\n` and `\t`
escaped. The first field is what to draw: a `meter` with its value, percentage,
state and meaning, a `map` of a disk with a `piece` for each partition, a `hop` on
the way to the internet, and so on. The comment of `emit` in
`rescue/rootfs/usr/local/lib/rescue.sh` lists them all. The interface
(`displays.c`) and the app (`rescue_displays.dart`) draw the same lines, leave out
kinds they do not know, and calculate nothing.

**Clone of a disk.** `rescue-clone` works with disks, or with raw images that a
read-only loop device shows as one. `ddrescue` does all copying. Its map comes from
`partclone`, which only tells the used parts of the file systems it knows, and from
`rescue-blocks` (`rescue/blocks/`); a volume that is locked, unknown or was not
closed is copied whole. The first MiB with the partition table is written last, so
a target that is not complete never looks like a disk. `plan` prints a word made
of both disks, their serial numbers, sizes and tables; the job gets it as an
argument, and refuses if a disk is not the same any more right before the first
write. Resizing happens on the target only. Volumes of LVM that `rescue-files`
has opened to be read do not count as use; any other active one does.

**Network shares.** `rescue-share` mounts a share once below `/run/rescue-shares`,
for all tools. It reads a password from its input or from a pipe that `rescue-share
key` makes, never from an argument, the environment or a file.

**Health of the PC.** `rescue score` (`lib/score.sh`) makes one number from 0 to 100.
Each check leaves the cost of its worst finding per area in
`/run/rescue/score`, and the last check to end starts the job `score` again. The
number is 100 less these costs: 80 for a failing disk or faulty memory, so that
nothing else can hide them, down to 5 for a worn battery. An area nobody checked
is `unknown`, costs nothing and is named beside the number. The guide lists all costs.
`rescue/tests/test_checks.py` checks them with invented PCs. SMART values are read
in `share/rescue/disk-health.awk`, with the sources of its limits.

The rescue system loads about 115 MB, two minutes at the 1 MB/s that USB full speed allows; a USB hub shared with
other slow devices can take 40 % off that. The firmware reads the card one piece
ahead, because the card and the cable would otherwise wait for each other. A
piece must stay below 8 KiB: the USB controller counts at most 127 packets per
transfer and hangs beyond. Images are read-only and smaller than 4 GiB (FAT32),
so systems that write to their drive, such as Tails, do not run.

**USB identity**: `303a:4007`, composite CDC + MSC + HID. The microSD is presented
**read-only**, so the serviced PC cannot change it and the firmware can read it at
the same time. Volume label `RDBG`. Only the card setup (§4.5) writes to it.

---

## 7. The app (controller)

Flutter, for Linux and Android. Its core is the Rust library `rdbg-app-core`.

```
          ┌──────────────── App (Linux & Android) ────────────────┐
 embedded │  Claude ────► TOOLS (one definition) ──► core ─────────│──BLE──► Device ──► Agent
 AI       │                 ▲                                     │
          │  (Linux only)   └── MCP over HTTP ◄── Claude Code     │
          └───────────────────────────────────────────────────────┘
```

- **The core is the one place tools are defined**, for the embedded AI and for
  external clients.
- **Embedded AI**: the app calls the Messages API over HTTP from Dart and runs the
  tools in-process.
- **MCP server** (Linux only): on localhost, for Claude Code
  (`claude mcp add --transport http …`). On Android nothing listens on a port.

### 7.1 Tools

From the agent: `run_command`; `session_open/send/read/close`;
`file_read/write/edit/list/stat/delete/mkdir/move`; `upload/download`; client
status. From the device: `inject_hid`, `fire_payload`, `set_layout` and others, so an
AI can drive a machine with broken input or sit in a boot menu.

`screenshot` and `pointer` let the AI see the screen and click in it. The core
refuses both, for the embedded AI and external Claude alike, until the operator
allows them in the app's settings; they are **off by default**, because everything
visible on the screen then goes to the Claude API. Coordinates are pixels of the
last screenshot. Elevation prompts stay with the human at the machine.

### 7.2 Rescue system

While the PC runs the rescue system, the app has the same tools as the screen of
the PC. It keeps no list of its own: if the agent is on Linux and its host is called
`rescue`, the app asks `rescue modules` for the names, texts and kinds of the tools
and draws a page for each kind. No other PC gets a command. What takes time is a job
of the PC (`rescue-job`), so it goes on without the app, and the app, the PC and
Claude see the same one. The app keeps one `rescue-job follow` open, which prints
every change; the core passes its lines on while it runs (`follow_command`). It is
one entry in the activity, with the source `app`, and is not ended by Stop. Restart
and switch-off are not offered during a copy, a clone or a repair. A clone and a
repair start only after their plan and a question. A share that needs a password is
opened with `share_open`, a request of the app only: the core asks for a pipe and
writes the password into it with `FsWrite`, so it is in no command and no log.
The health ring on the first page comes from the module of the kind `score`; a
rescue system from before it still shows the worst result in words.

---

## 8. Bootstrap sequences

`rdbg-app-core/catalog.json` is the one list of supported systems: Windows, the
Linux distributions with their desktops, and a PC without a desktop. A desktop
names the keys that open a place for a command, and which of four commands goes
there. The app, Claude's tools and the website read this file; its `tested` fields
say on what a start was really tried. The operator picks the system, and the app
sends the steps to the device, whose `set_mode` follows from the choice. The device
types, via HID (scancodes mapped through the selected layout, **DE default**):

- **Windows**: `Win+R` → a one-liner (in a visible window) that locates the
  removable drive by volume label and runs `rdbg.exe` from it. With `--admin`
  the agent asks for administrator rights first; UAC is accepted by the
  operator/owner. If they decline, it runs without these rights.
- **Linux with a run dialog** (GNOME, KDE, Xfce, Cinnamon, MATE, LXQt, LXDE):
  `Alt+F2` → a command that has udisks open the drive, unless the desktop has done
  it, and runs `rdbg.sh`. That opens the terminal of the desktop. Everything
  special is in one pair of single quotes, for any login shell, and variables are
  written `${D}`, because the dialog of Xfce replaces `$D` itself.
- **Linux with a key for the terminal** (Budgie, COSMIC, Sway and others): the
  same command in that terminal.
- **Bare Linux**: the operator signs in on a text console. The device presses
  `Ctrl+Alt+F6`, which systemd keeps free for a login, and types `yz/` at the
  prompt. The operator looks at the PC and says what it shows: this finds a wrong
  keyboard layout and an open shell before a password is typed. Then the device
  types user name, password and a command that mounts the drive read-only at
  `/run/rdbg` with sudo, doas, run0 or su and runs the agent in the foreground.
  When the agent ends, the command unmounts, removes the directory and logs out.
  If sudo asks for the password, it is typed again only when the operator presses
  the button for it.

`rdbg.sh` needs only a POSIX shell with BusyBox tools. Where the drive is mounted
`noexec` it says so and copies nothing.

The agent then auto-detects the CDC port by VID/PID and connects over the data
pipe. On unplug, the drive and serial port vanish and the agent exits.

**Keyboard-layout note:** HID sends scancodes that the OS maps through the active
layout. A US-oriented payload mistypes on a German layout. Start commands are kept
short and the layout tables (DE default, US alternate) live on the SD card.

---

## 9. Security model

- **Data pipe (app ↔ agent):** Noise encryption runs **end-to-end** through
  the device. The device sees only ciphertext.
- **Control channel (app ↔ device):** secured by **BLE bonding**; a new device
  needs the button on the dongle, except for the first one. This channel can
  trigger HID, so the device must only accept control commands from a bonded,
  authenticated app.
- **SD card:** it can only be written in the card setup, which nothing that the
  running firmware offers on USB or Bluetooth can start. The request needs write
  access to the flash, and whoever has that could replace the firmware anyway.
- The operator accepts all elevation prompts; the tool never suppresses them.
- **Password for a network share** in the rescue system: also a request of the
  app's own dialog. It goes to the agent inside Noise, into a pipe on the PC, and is
  kept nowhere. Whoever is root there could read it in that moment, and the open
  share is usable by every tool, including Claude.
- **Password for a text console:** a request of the app's own page, not a tool, so
  neither Claude nor an MCP client can sign in. The app keeps it in memory until
  the agent connects, the page is left or three minutes are over. It is in no
  setting, log, event or error, and Android leaves its page out of screenshots.
  It does pass through the device, like everything that the device types.

---

## 10. Performance expectations

- Serviced-PC link (USB-CDC, Full-Speed): **~1 MB/s ceiling**.
- BLE: 25 to 60 KB/s, see §6.1.
- Live view at 100 Kbps: 7–9 pictures per second. A whole 1280 x 720 screen is
  legible about 5 seconds after it stops moving, a screenshot takes as long.
- Good for shells, control, and small files. For files of more than one or two MB
  a USB stick or a download on the serviced machine is faster.
