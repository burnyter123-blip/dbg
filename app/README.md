# rdbg app

Controls the rdbg USB device over Bluetooth LE: starts the agent on the client,
runs commands, moves files, shows the client's screen, types and points, and lets
Claude do the same.

## Build and run

Needs Flutter, cargo and the GTK headers. The build compiles the Rust library
`rdbg-app-core` from `../rdbg`.

    flutter run                        # debug, with the simulated device
    flutter build linux                # release, without it
    build/linux/x64/release/bundle/add-to-menu.sh   # menu entry with the icon
    RDBG_SIMULATOR=1 flutter build linux

**The simulated device only simulates the USB dongle. Its agent is real and runs
commands on this computer.** With the simulator compiled in,
`RDBG_CLAUDE_ENDPOINT` points Claude at a mock of the Messages API.

## Test

    flutter analyze && flutter test    # also builds and uses the Rust library
    (cd ../rdbg && cargo test)

## Structure

- `lib/core`: `Backend`, implemented by `RustCore` through FFI. Tools, MCP
  server, and agent protocol are in the Rust library.
- `lib/link`: `DeviceTransport` and `DeviceLink`, implemented for BlueZ,
  Android and the simulator.
- `lib/platform`: `PlatformServices`, what differs per operating system.
- `lib/screen`: the live view of the client's screen: what part of it is asked
  for, where a position in the picture lies on the screen, and the pointer.
- `lib/assistant`: the Messages API and the tool loop.
- `lib/actions`: the format of actions, DuckyScript import, and what runs them.
  The included actions are in `assets/actions`.
- `lib/ui`: `Shell` holds the pages: one after the other below 860 px and on
  phones, next to a list and the chat with Claude in larger windows. `frame.dart`
  is what every page has in common, `theme.dart` the colours and letters.
- `tool/icons.py`: builds the icon font and `lib/ui/icons.dart` from Lucide. An
  icon that is not in its list is not in the app.

## Actions

An action is a YAML file: questions, then steps.

    name: Install a program
    description: Shown below the name.
    system: windows                # or linux; without it, both
    admin: true                    # the agent must have administrator rights
    inputs:
      - id: program                # a variable of the scripts
        label: Which one?
        type: select               # text, number, checkbox, select, multiselect
        options: {7zip.7zip: 7-Zip, VideoLAN.VLC: VLC}
    steps:
      - name: Install it
        run: winget install --id $program --exact
        timeout: 20                # minutes, 10 without it
      - ask:                       # questions in the middle
          - {id: again, label: Restart now, type: checkbox, required: false}
      - pause: Close all programs on the PC.
        when: again
      - run: Restart-Computer
        when: again

- `run` needs the agent. The shell is PowerShell on Windows and `sh` on Linux;
  `shell: cmd` gets no variables. `save: found` keeps the output, and
  `options: {from: found}` offers its lines (`value|label`). `may_fail: true` goes
  on after an error.
- `type` uses the keyboard of the dongle and works without the agent:
  `- type: [{keys: win+r}, {delay: 500}, {text: "ping {{host}}"}, {keys: enter}]`.
- `when` takes `name`, `not name`, `name == value`, `name != value` and
  `name has value`.
- Answers are variables with their quotes in place, so they never become commands.

DuckyScript (Flipper Zero, Rubber Ducky) is converted when it is added. `DEFINE`
becomes a question, and a line without a counterpart becomes a pause that shows it.
Where Windows or `sudo` asks for administrator rights, the action waits for the
person at the PC, also when the script would have answered.

## The screen of the client

The Screen page needs the agent. The view uses most of the Bluetooth link, so it
starts with a button, stops when the page or the app is left and goes on when the
operator comes back. "Smooth", "Balanced" and "Sharp" trade pictures per second
for detail.

A mouse acts on the picture directly, and a click sends the keys of this keyboard
to the client until the right Ctrl key is pressed. With fingers, a tap clicks, a
long press is a right click and one finger drags, or only moves the pointer when
that is chosen. Two fingers scroll, or enlarge and move the picture; an enlarged
part is then fetched with more detail.

"Let Claude see the screen and use the pointer" in the settings is off at first.
It applies to Claude in the app and to MCP clients. Turning it off works at once;
turning it on reaches Claude with the next new chat, because the tools of a
chat cannot change. A chat holds at most 100 pictures and 20 MB of them. Later ones
are not sent, and the chat says so.

The simulated device shows the screen of this computer. To keep the desktop out of
it, start the app in an X server of its own:

    Xvfb :97 -screen 0 1920x1080x24 -noreset &
    env -u WAYLAND_DISPLAY -u XAUTHORITY DISPLAY=:97 flutter run

## Android

Needs the Android SDK, the NDK and the Rust targets `aarch64-linux-android` and
`x86_64-linux-android`. Gradle builds the Rust library, without the MCP server.

    flutter run                        # debug, with the simulated device
    flutter build apk                  # release, without it
    RDBG_SIMULATOR=1 flutter build apk

For a mock of the Messages API, add
`--dart-define=RDBG_CLAUDE_ENDPOINT=http://127.0.0.1:8099/` to a build with the
simulator.

Releases are signed with the debug key until `android/key.properties` exists. It
is ignored by git and names the real one: `storeFile`, `storePassword`,
`keyAlias`, `keyPassword`.

The Kotlin code in `android/app/src/main/kotlin` belongs to `AndroidTransport` and
`AndroidServices`: `GattLink.kt` is one Bluetooth connection, `Bluetooth.kt` scans
and pairs, `ConnectionService.kt` shows the notification while connected,
`Documents.kt` copies files between the system's picker and the app's cache, and
`Host.kt` keeps the app running without its window and tells whether the system asks
for high contrast.
