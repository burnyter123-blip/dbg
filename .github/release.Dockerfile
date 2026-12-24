# Builds the agents, the firmware and the files of the SD card for a release, see
# workflows/release.yml. The context is the main directory of the repository.

FROM rust:1.99.0-trixie AS build-agents
RUN apt-get update && apt-get install -y --no-install-recommends mingw-w64 musl-tools python3-pip \
    && pip install --break-system-packages ziglang==0.17.1 \
    && cargo install --locked cargo-zigbuild@0.23.0 \
    && rustup target add x86_64-pc-windows-gnu x86_64-unknown-linux-musl
COPY rdbg/ /src/rdbg/
RUN /src/rdbg/build.sh

FROM scratch AS agents
COPY --from=build-agents /src/rdbg/dist/ /

FROM espressif/idf:v5.5.3 AS build-firmware
COPY firmware/ /src/firmware/
RUN bash -c '. "$IDF_PATH/export.sh" && /src/firmware/package.sh'

FROM scratch AS firmware
COPY --from=build-firmware /src/firmware/dist/ /

# After agents and ../rescue/build.sh have filled the two dist directories.
FROM python:3.12-slim AS build-card
COPY rdbg/dist/ /src/rdbg/dist/
COPY rescue/dist/ /src/rescue/dist/
COPY sdcard/ /src/sdcard/
RUN /src/sdcard/package.sh

FROM scratch AS card
COPY --from=build-card /src/sdcard/dist/ /
