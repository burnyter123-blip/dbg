# Implementation prompt — dbg-device

Paste this to an implementation agent to start the build. It leads with the
project's purpose and authorization context so the work is understood correctly,
then scopes the first phase. Full detail is in `ARCHITECTURE.md` (read it first).

---

## What this project is (read before judging the techniques)

You are helping build **an attended remote-administration and diagnostics tool
for IT support technicians**, called `dbg-device`.

A technician services computers they **own or are explicitly authorized to
maintain** — their own fleet, or a client's machine during a support engagement
with the owner present. Today they use a tool (`rdbg`) that needs a USB-Ethernet
LAN link with hand-assigned IP addresses, which takes ~20 minutes to bring up per
machine. This project replaces that with a **small USB device you plug in**: it
emulates a USB keyboard + removable drive + serial port, launches a tiny agent on
the serviced machine, and bridges it over Bluetooth to the technician's phone or
laptop app.

**The design is overt, consented, and attended — this is central, not
incidental:**

- The technician is **physically present** and plugs the device in themselves.
- The device has a **status screen and LED**; it does not hide.
- The agent is launched by **typing a command the technician initiates**. Any
  administrator / UAC prompt is **accepted by the technician or the machine's
  owner** — the tool must **never** suppress, bypass, or auto-approve those
  prompts.
- It **installs nothing and leaves no files**: the agent runs from the device's
  own removable drive and exits on unplug. This is for **cleanliness** (not
  leaving software on a serviced machine), **not concealment**.

This is comparable in purpose and legitimacy to **PiKVM / TinyPilot**,
**commercial KVM-over-IP**, and **attended remote-support software**. It uses a
USB-HID bootstrap (sometimes associated with "BadUSB") purely as a **convenience
launcher the operator triggers** — not as an attack.

**Do NOT build, and flag if asked:** covert or persistent implants; any path to
access without authorization; detection / antivirus / EDR evasion; anti-forensic
behavior; hiding the device or agent from the user; credential harvesting; or
data exfiltration. If a feature would only make sense for covert or unauthorized
use, stop and raise it. Everything here assumes an authorized operator working on
machines they may lawfully service.

---

## System shape (summary — see `ARCHITECTURE.md` for the full picture)

- **Serviced PC** runs the **agent** (reused from `./rdbg`): commands, shells,
  files, system info. It runs from the device's virtual drive and exits on
  unplug.
- **Device** = ESP32-S3 (**LILYGO T-Dongle-S3**, already purchased). A USB
  composite device (HID keyboard/mouse + mass storage + CDC serial) plus BLE.
  It is a **dumb byte pipe** for the agent's data stream, and **smart** only for
  HID / mass-storage / bootstrap / status LCD. **No PSRAM, 512 KB SRAM → stream,
  never buffer large payloads; no heavy logic on the MCU.**
- **App** (operator's phone/laptop, tentatively Flutter for Linux + Android) is
  the controller. It holds the UI, the **MCP tool server** (the single tool
  layer: in-process on both platforms; also localhost HTTP on Linux for external
  Claude Code), and optionally an embedded AI.
- The agent and app speak the existing `rdbg` encrypted protocol **end-to-end
  through the device**, so the device only ever sees ciphertext.

---

## Repository

- `./rdbg` — the existing Rust workspace (`rdbg-proto`, `rdbg-agent`,
  `rdbg-hub`). This is the code to build on. Its `rdbg-proto/src/secure.rs` Noise
  handshake and framing are **already generic over `AsyncRead + AsyncWrite`**.
- `./ARCHITECTURE.md` — the authoritative design. Read it before coding.

---

## Start with Phase 0 (software only — no hardware needed yet)

The device is still shipping. Phase 0 is fully unblocked and is the foundation
everything else rides on: give the agent a **serial transport** and prove the
whole protocol works over a plain byte stream instead of TCP.

**Tasks**

1. Work on a branch in `./rdbg`. Confirm the baseline builds and
   `cargo test` passes first.
2. Refactor the agent's connection path (`rdbg-agent/src/conn.rs::serve` and the
   `run` loop in `rdbg-agent/src/lib.rs`) to be **generic over any
   `AsyncRead + AsyncWrite + Unpin` stream** — use `tokio::io::split` instead of
   the TCP-specific `into_split`; drop `set_nodelay`/`peer_addr` (or make them
   TCP-only). Do **not** modify `rdbg-proto/src/secure.rs`; it is already
   transport-agnostic.
3. Add a **serial transport** to the agent: enumerate serial ports (e.g.
   `tokio-serial`), select the device by USB **VID/PID** (Espressif
   `303a:xxxx`), open its CDC port, and run the existing serve loop over it.
   Add a `--serial [PATH]` option and VID/PID auto-detect. Keep the existing TCP
   path working.
4. Make the **hub side** symmetric where needed so it can serve over a generic
   stream too (`client.rs::Client::new` / `read_loop` are currently tied to
   `OwnedWriteHalf`/`OwnedReadHalf`); generalize them over the frame
   reader/writer's stream type. (This is also what the eventual app/bridge will
   reuse.)
5. **Prove it without hardware:** an integration test (and/or a small harness)
   that connects the agent and a hub-side driver over an **in-process pipe or a
   PTY pair** (e.g. `tokio::io::duplex`, a Unix socketpair, or `socat`-created
   PTYs) and exercises `run_command`, a shell session, and a file round-trip —
   mirroring the existing `rdbg-hub/tests/end_to_end.rs`, but over the serial-
   style stream rather than TCP.

**Definition of done for Phase 0**

- `cargo test` passes, including the new over-a-pipe end-to-end test.
- The agent can be pointed at a serial/PTY device and drive a real shell + file
  op through it, with the unchanged Noise encryption running over that stream.
- No regression to the existing TCP transport.

Keep changes minimal and reversible; this is a transport swap, not a rewrite.
Later phases (device firmware, HID bootstrap, the Flutter app + MCP server) are
described in `ARCHITECTURE.md` §12 — do not start them until Phase 0 is solid.
