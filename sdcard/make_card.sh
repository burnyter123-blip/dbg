#!/bin/sh
set -eu

label=RDBG
here=$(cd "$(dirname "$0")" && pwd)
agents=$here/../dist/agents
rescue=$here/../dist/rescue
programs="rdbg-amd64.exe rdbg-arm64.exe rdbg-x86.exe
rdbg-linux-x86_64.com rdbg-linux-aarch64.com rdbg-linux-arm.com rdbg-linux-x86.com
rdbg-wayland-x86_64.com rdbg-wayland-aarch64.com"

fail() {
    echo "make_card.sh: $*" >&2
    exit 1
}

fill() {
    mkdir -p "$1/drive" "$1/images" "$1/tools"
    cp -r "$here/files/layouts" "$1/"
    cp "$here/files/rdbg.sh" "$here/files/rdbg.cmd" "$1/drive/"
    for file in $programs; do
        cp "$agents/$file" "$1/drive/$file"
    done
    cp "$rescue/rescue.iso" "$1/images/"
    cp "$rescue"/*.pack "$1/tools/"
}

fill_directory() {
    [ -d "$1" ] || fail "$1 is not a directory"
    fill "$1"
    sync -f "$1"
    echo "Filled $1"
}

create_image() {
    ! [ -e "$1" ] || fail "$1 already exists"
    work=$(mktemp -d "$1.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    mkdir "$work/card"
    fill "$work/card"
    truncate -s 1G "$work/card.img"
    mkfs.vfat -F 32 -s 8 -n "$label" "$work/card.img" >/dev/null
    mcopy -s -Q -i "$work/card.img" "$work"/card/* ::
    cp --sparse=always "$work/card.img" "$1"
    echo "Created $1"
}

for file in $programs; do
    [ -f "$agents/$file" ] || fail "$agents/$file is missing; build it with release/agents.sh"
done

for file in rescue.iso rescue-drivers.pack rescue32-drivers.pack; do
    [ -f "$rescue/$file" ] || fail "$rescue/$file is missing; build it with rescue/build.sh"
done

if [ $# -eq 1 ] && [ "${1#-}" = "$1" ]; then
    fill_directory "$1"
elif [ $# -eq 2 ] && [ "$1" = --image ]; then
    create_image "$2"
else
    fail "usage: make_card.sh DIRECTORY | --image FILE"
fi
