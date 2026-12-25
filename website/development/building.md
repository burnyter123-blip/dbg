# Build from source

The source code is in <Source>one repository</Source>. The parts are built separately, and all commands below start in its main directory. They are written for Linux.

| Directory | Part | Written in |
|---|---|---|
| `firmware` | Firmware of the dongle | C, ESP-IDF |
| `rdbg` | Agent, and the core of the app | Rust |
| `app` | App for Android and Linux | Dart, Flutter |
| `rescue` | Rescue system | Debian in a container |
| `sdcard` | Files of the SD card | Shell |
| `docs` | This website, with the flasher | VitePress |

[Flashing](/flash) takes the firmware and the files for the card from the latest release. You only need the following to change something, and for the app.

## Agent

You need Rust with two more targets, a C compiler for each, and `cargo-zigbuild` with zig. On Debian and Ubuntu:

```sh
sudo apt install mingw-w64 musl-tools
rustup target add x86_64-pc-windows-gnu x86_64-unknown-linux-musl
cargo install cargo-zigbuild
pip install ziglang
rdbg/build.sh
```

The programs are then in `rdbg/dist`. To test:

```sh
cd rdbg && cargo test
```

The tests run a real agent on your computer. The one for the screen needs `Xvfb` and `xsetroot`.

## Rescue system

You need Docker with buildx.

```sh
rescue/build.sh
```

The image is then `rescue/dist/rescue.img`.

## SD card

The flasher fills the card. While you work on the agent or the rescue system, you can also copy your own build to a card that is formatted with FAT32 and called `RDBG`:

```sh
sdcard/make_card.sh /media/$USER/RDBG
```

`sdcard/make_card.sh --image rdbg.img` makes an image for a whole card instead.

## App

You need Flutter, cargo and the headers of GTK.

```sh
cd app
flutter build linux
build/linux/x64/release/bundle/add-to-menu.sh
```

The second command adds the app to the menu of your desktop. For Android, you also need the Android SDK, the NDK and the Rust targets `aarch64-linux-android` and `x86_64-linux-android`:

```sh
flutter build apk
```

It is signed with the debug key until you name another one in `android/key.properties`.

To try the app without a dongle, use `flutter run`. It has a simulated one.

::: danger The simulated dongle has a real agent
Commands that you run in it run on your own computer.
:::

## Firmware

You only need this to change the firmware. Install [ESP-IDF 5.5.3](https://docs.espressif.com/projects/esp-idf/en/v5.5.3/esp32s3/get-started/index.html), then:

```sh
. ~/.espressif/esp-idf/v5.5.3/export.sh
cd firmware
idf.py build
idf.py -p /dev/ttyACM0 flash
```

This writes the firmware but no board settings, so a new board gets those of the T-Dongle-S3. The serial log is on GPIO 43 with 115200 baud.

The tests run on your computer and need `libxkbcommon-dev`:

```sh
cmake -S host_test -B build_host
cmake --build build_host
ctest --test-dir build_host --output-on-failure
```

### Flash your own build from this website

`firmware/package.sh` builds the firmware of a release, and `sdcard/package.sh` collects the files for the card. The second one needs the agent and the rescue system. The website can then offer them instead of the latest release:

```sh
firmware/package.sh
sdcard/package.sh
cd docs
pnpm install
pnpm firmware --from ../dist/firmware ../dist/sdcard
pnpm dev
```

Open the address that it prints. Web Serial works there, because browsers trust `localhost`.

## Make a release

Set the version in `firmware/CMakeLists.txt` and push a tag such as `v0.1.0`. The workflow “Release” builds everything and publishes it. It needs a runner with Docker.

Without such a runner, build the parts on your own computer. Then publish them with a token that may write to the repository:

```sh
rdbg/build.sh
rescue/build.sh --no-cache
firmware/package.sh
sdcard/package.sh
TOKEN=… SERVER=https://git.example.org REPOSITORY=owner/name \
  release/publish.sh v0.1.0 firmware/dist sdcard/dist
```

Run the workflow “Website” afterwards, if the release has not started it.
