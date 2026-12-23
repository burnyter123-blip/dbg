#!/bin/sh
# Builds the binaries into dist/:
#   rdbg.exe  - agent for Windows clients (x64, no dependencies)
#   rdbg      - agent for Linux clients (x64, fully static)
#   rdbg-wayland - shows the agent the screen of a Wayland desktop (x64, glibc
#               2.31 or newer; loads the PC's PipeWire library when it starts)
#   rdbg-hub  - MCP server for this laptop (contains the two agents)
#
# rdbg-wayland needs cargo-zigbuild and zig to work with the C library of older
# distributions: cargo install cargo-zigbuild; pip install ziglang
set -eu
cd "$(dirname "$0")"

cargo build --release -p rdbg-agent --target x86_64-pc-windows-gnu
cargo build --release -p rdbg-agent --target x86_64-unknown-linux-musl
cargo zigbuild --release -p rdbg-wayland --target x86_64-unknown-linux-gnu.2.31

mkdir -p dist
cp target/x86_64-pc-windows-gnu/release/rdbg.exe dist/rdbg.exe
cp target/x86_64-unknown-linux-musl/release/rdbg dist/rdbg
cp target/x86_64-unknown-linux-gnu/release/rdbg-wayland dist/rdbg-wayland

# The hub carries both agents for its download page, so it is built last.
cargo build --release -p rdbg-hub --features embed-agents
cp target/release/rdbg-hub dist/rdbg-hub
ls -lh dist
