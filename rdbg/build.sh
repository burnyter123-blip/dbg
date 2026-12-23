#!/bin/sh
# Builds the three binaries into dist/:
#   rdbg.exe  - agent for Windows clients (x64, no dependencies)
#   rdbg      - agent for Linux clients (x64, fully static)
#   rdbg-hub  - MCP server for this laptop (contains the two agents)
set -eu
cd "$(dirname "$0")"

cargo build --release -p rdbg-agent --target x86_64-pc-windows-gnu
cargo build --release -p rdbg-agent --target x86_64-unknown-linux-musl

mkdir -p dist
cp target/x86_64-pc-windows-gnu/release/rdbg.exe dist/rdbg.exe
cp target/x86_64-unknown-linux-musl/release/rdbg dist/rdbg

# The hub carries both agents for its download page, so it is built last.
cargo build --release -p rdbg-hub --features embed-agents
cp target/release/rdbg-hub dist/rdbg-hub
ls -lh dist
