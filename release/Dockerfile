FROM rust:1.99.0-trixie AS agents-tools
RUN apt-get update \
    && apt-get install -y --no-install-recommends mingw-w64 musl-tools python3-pip llvm-19 clang-19 \
    && ln -s /usr/lib/llvm-19/bin/llvm-windres /usr/local/bin/aarch64-w64-mingw32-windres \
    && ln -s /usr/lib/llvm-19/bin/llvm-ar /usr/lib/llvm-19/bin/clang /usr/local/bin/ \
    && pip install --break-system-packages ziglang==0.17.1 \
    && cargo install --locked cargo-zigbuild@0.23.0 \
    && rustup target add x86_64-pc-windows-gnu i686-pc-windows-gnu aarch64-pc-windows-gnullvm \
        x86_64-unknown-linux-musl aarch64-unknown-linux-musl armv7-unknown-linux-musleabihf \
        i686-unknown-linux-musl aarch64-unknown-linux-gnu

FROM agents-tools AS agents-source
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY crates/ crates/

FROM agents-source AS build-windows
RUN cargo build --release -p rdbg-agent --target x86_64-pc-windows-gnu --target i686-pc-windows-gnu
RUN WINDRES=aarch64-w64-mingw32-windres cargo zigbuild --release -p rdbg-agent --target aarch64-pc-windows-gnullvm

FROM scratch AS windows
COPY --from=build-windows /src/target/x86_64-pc-windows-gnu/release/rdbg.exe /rdbg-amd64.exe
COPY --from=build-windows /src/target/i686-pc-windows-gnu/release/rdbg.exe /rdbg-x86.exe
COPY --from=build-windows /src/target/aarch64-pc-windows-gnullvm/release/rdbg.exe /rdbg-arm64.exe

FROM agents-source AS build-linux-common
RUN cargo build --release -p rdbg-agent --target x86_64-unknown-linux-musl
RUN cargo zigbuild --release -p rdbg-agent --target aarch64-unknown-linux-musl

FROM scratch AS linux-common
COPY --from=build-linux-common /src/target/x86_64-unknown-linux-musl/release/rdbg /rdbg-linux-x86_64.com
COPY --from=build-linux-common /src/target/aarch64-unknown-linux-musl/release/rdbg /rdbg-linux-aarch64.com

FROM agents-source AS build-linux-other
RUN cargo zigbuild --release -p rdbg-agent --target armv7-unknown-linux-musleabihf --target i686-unknown-linux-musl

FROM scratch AS linux-other
COPY --from=build-linux-other /src/target/armv7-unknown-linux-musleabihf/release/rdbg /rdbg-linux-arm.com
COPY --from=build-linux-other /src/target/i686-unknown-linux-musl/release/rdbg /rdbg-linux-x86.com

FROM agents-source AS build-wayland
RUN cargo zigbuild --release -p rdbg-wayland --target x86_64-unknown-linux-gnu.2.31
RUN cargo zigbuild --release -p rdbg-wayland --target aarch64-unknown-linux-gnu.2.31

FROM scratch AS wayland
COPY --from=build-wayland /src/target/x86_64-unknown-linux-gnu/release/rdbg-wayland /rdbg-wayland-x86_64.com
COPY --from=build-wayland /src/target/aarch64-unknown-linux-gnu/release/rdbg-wayland /rdbg-wayland-aarch64.com

FROM scratch AS agents
COPY --from=windows / /
COPY --from=linux-common / /
COPY --from=linux-other / /
COPY --from=wayland / /

FROM espressif/idf:v5.5.3 AS build-firmware
COPY firmware/ /src/firmware/
RUN bash -c '. "$IDF_PATH/export.sh" && idf.py -C /src/firmware -B /build -D SDKCONFIG=/build/sdkconfig build'

FROM scratch AS firmware
COPY --from=build-firmware /build/ /

FROM ghcr.io/cirruslabs/android-sdk:36 AS apps-tools
ARG FLUTTER=3.44.6
RUN apt-get update && apt-get install -y --no-install-recommends \
        clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev liblzma-dev git curl unzip xz-utils \
    && git clone --depth 1 --branch "$FLUTTER" https://github.com/flutter/flutter.git /opt/flutter
COPY --from=rust:1.99.0-trixie /usr/local/cargo /usr/local/cargo
COPY --from=rust:1.99.0-trixie /usr/local/rustup /usr/local/rustup
ENV CARGO_HOME=/usr/local/cargo RUSTUP_HOME=/usr/local/rustup PATH=/opt/flutter/bin:/usr/local/cargo/bin:$PATH
RUN rustup target add aarch64-linux-android x86_64-linux-android && flutter precache --android --linux

FROM apps-tools AS apps-source
WORKDIR /src/app
COPY Cargo.toml Cargo.lock /src/
COPY crates/ /src/crates/
COPY flasher/ /src/flasher/
COPY rescue/rootfs/usr/local/share/rescue/modules /src/rescue/rootfs/usr/local/share/rescue/
COPY app/ ./

FROM apps-source AS build-android
RUN --mount=type=secret,id=key,target=/src/app/android/key.properties \
    --mount=type=secret,id=keystore,target=/src/app/android/release.jks \
    flutter build apk --release

FROM scratch AS android
COPY --from=build-android /src/app/build/app/outputs/flutter-apk/app-release.apk /rdbg-android.apk

FROM apps-source AS build-linux
RUN flutter build linux --release \
    && tar -C build/linux/x64/release -czf /rdbg-linux-x64.tar.gz --transform 's/^bundle/rdbg/' bundle

FROM scratch AS linux
COPY --from=build-linux /rdbg-linux-x64.tar.gz /
