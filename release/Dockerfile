ARG FLUTTER=3.44.6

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

FROM agents-tools AS build-agents
COPY Cargo.toml Cargo.lock /src/
COPY crates/ /src/crates/
COPY release/agents.sh /src/release/
ARG AGENTS=""
RUN /src/release/agents.sh $AGENTS

FROM scratch AS agents
COPY --from=build-agents /src/dist/agents/ /

FROM espressif/idf:v5.5.3 AS build-firmware
COPY firmware/ /src/firmware/
COPY website/boards/ /src/website/boards/
RUN bash -c '. "$IDF_PATH/export.sh" && /src/firmware/package.sh'

FROM scratch AS firmware
COPY --from=build-firmware /src/dist/firmware/ /

FROM python:3.12-slim AS build-card
COPY dist/agents/ /src/dist/agents/
COPY dist/rescue/ /src/dist/rescue/
COPY sdcard/ /src/sdcard/
RUN /src/sdcard/package.sh

FROM scratch AS card
COPY --from=build-card /src/dist/sdcard/ /

FROM ghcr.io/cirruslabs/android-sdk:36 AS apps-tools
ARG FLUTTER
RUN apt-get update && apt-get install -y --no-install-recommends \
        clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev liblzma-dev git curl unzip xz-utils \
    && git clone --depth 1 --branch "$FLUTTER" https://github.com/flutter/flutter.git /opt/flutter
COPY --from=rust:1.99.0-trixie /usr/local/cargo /usr/local/cargo
COPY --from=rust:1.99.0-trixie /usr/local/rustup /usr/local/rustup
ENV CARGO_HOME=/usr/local/cargo RUSTUP_HOME=/usr/local/rustup PATH=/opt/flutter/bin:/usr/local/cargo/bin:$PATH
RUN rustup target add aarch64-linux-android x86_64-linux-android && flutter precache --android --linux

FROM apps-tools AS build-apps
COPY Cargo.toml Cargo.lock /src/
COPY crates/ /src/crates/
COPY flasher/ /src/flasher/
COPY app/ /src/app/
COPY release/apps.sh /src/release/
ARG APPS=""
RUN --mount=type=secret,id=key,target=/src/app/android/key.properties \
    --mount=type=secret,id=keystore,target=/src/app/android/release.jks \
    /src/release/apps.sh $APPS

FROM scratch AS apps
COPY --from=build-apps /src/dist/apps/ /
