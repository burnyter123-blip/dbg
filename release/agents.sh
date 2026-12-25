#!/bin/sh
# Builds the agents into dist/agents. rdbg-wayland is linked against an old glibc with
# cargo-zigbuild, so that it starts on older distributions.
set -eu
cd "$(dirname "$0")/.."

cargo build --release -p rdbg-agent --target x86_64-pc-windows-gnu
cargo build --release -p rdbg-agent --target x86_64-unknown-linux-musl
cargo zigbuild --release -p rdbg-wayland --target x86_64-unknown-linux-gnu.2.31

mkdir -p dist/agents
cp target/x86_64-pc-windows-gnu/release/rdbg.exe dist/agents/rdbg.exe
cp target/x86_64-unknown-linux-musl/release/rdbg dist/agents/rdbg
cp target/x86_64-unknown-linux-gnu/release/rdbg-wayland dist/agents/rdbg-wayland
ls -lh dist/agents
