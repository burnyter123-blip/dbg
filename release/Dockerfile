# The tools of a release, see ../.github/workflows/release.yml. The context is the repository.

FROM rust:1.99.0-trixie AS build-agents
RUN apt-get update && apt-get install -y --no-install-recommends mingw-w64 musl-tools python3-pip \
    && pip install --break-system-packages ziglang==0.17.1 \
    && cargo install --locked cargo-zigbuild@0.23.0 \
    && rustup target add x86_64-pc-windows-gnu x86_64-unknown-linux-musl
COPY Cargo.toml Cargo.lock /src/
COPY crates/ /src/crates/
COPY release/agents.sh /src/release/
RUN /src/release/agents.sh

FROM scratch AS agents
COPY --from=build-agents /src/dist/agents/ /

FROM espressif/idf:v5.5.3 AS build-firmware
COPY firmware/ /src/firmware/
RUN bash -c '. "$IDF_PATH/export.sh" && /src/firmware/package.sh'

FROM scratch AS firmware
COPY --from=build-firmware /src/dist/firmware/ /

# After the agents and the rescue system are in dist.
FROM python:3.12-slim AS build-card
COPY dist/agents/ /src/dist/agents/
COPY dist/rescue/ /src/dist/rescue/
COPY sdcard/ /src/sdcard/
RUN /src/sdcard/package.sh

FROM scratch AS card
COPY --from=build-card /src/dist/sdcard/ /
