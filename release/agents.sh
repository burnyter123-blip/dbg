#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

windows() {
    command=$1 target=$2 name=$3
    shift 3
    env "$@" cargo "$command" --release -p rdbg-agent --target "$target"
    cp "target/$target/release/rdbg.exe" "dist/agents/rdbg-$name.exe"
}

linux() {
    cargo "$1" --release -p rdbg-agent --target "$2"
    cp "target/$2/release/rdbg" "dist/agents/rdbg-linux-$3.com"
}

wayland() {
    cargo zigbuild --release -p rdbg-wayland --target "$1-unknown-linux-gnu.2.31"
    cp "target/$1-unknown-linux-gnu/release/rdbg-wayland" "dist/agents/rdbg-wayland-$1.com"
}

rm -rf dist/agents
mkdir -p dist/agents
for group in ${@:-windows linux-common linux-other wayland}; do
    case $group in
    windows)
        windows build x86_64-pc-windows-gnu amd64
        windows build i686-pc-windows-gnu x86
        windows zigbuild aarch64-pc-windows-gnullvm arm64 WINDRES=aarch64-w64-mingw32-windres
        ;;
    linux-common)
        linux build x86_64-unknown-linux-musl x86_64
        linux zigbuild aarch64-unknown-linux-musl aarch64
        ;;
    linux-other)
        linux zigbuild armv7-unknown-linux-musleabihf arm
        linux zigbuild i686-unknown-linux-musl x86
        ;;
    wayland)
        wayland x86_64
        wayland aarch64
        ;;
    *)
        echo "agents.sh: there is no group $group" >&2
        exit 1
        ;;
    esac
done
ls -lh dist/agents
