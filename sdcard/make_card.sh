#!/bin/sh
# Puts the files of the dongle's microSD card into place.
#
#   make_card.sh DIRECTORY            fill a mounted card (or any directory)
#   make_card.sh --image FILE         create a 1 GiB FAT32 image named RDBG
#
# The agents come from ../rdbg/dist, or from the directory in $AGENTS, and the
# rescue system from ../rescue/dist. Your own tools for the rescue system go into
# the directory "tools" of the card.
#
# This script never formats or writes to a device: writing the image to a card,
# or formatting a card, is up to you.
set -eu

label=RDBG
here=$(cd "$(dirname "$0")" && pwd)
agents=${AGENTS:-$here/../rdbg/dist}
rescue=$here/../rescue/dist/rescue.img

fail() {
    echo "make_card.sh: $*" >&2
    exit 1
}

fill() {
    cp -r "$here/card/." "$1/"
    cp "$agents/rdbg.exe" "$1/rdbg.exe"
    cp "$agents/rdbg" "$1/rdbg"
    # The names under which VFAT mounts let them run, see rdbg.sh.
    cp "$agents/rdbg" "$1/rdbg-linux.com"
    cp "$agents/rdbg-wayland" "$1/rdbg-wayland.com"
    mkdir -p "$1/images" "$1/tools"
    cp "$rescue" "$1/images/rescue.img"
}

fill_directory() {
    [ -d "$1" ] || fail "$1 is not a directory"
    fill "$1"
    sync -f "$1"
    if mountpoint -q "$1"; then
        found=$(findmnt -nfo LABEL --mountpoint "$1")
        [ "$found" = "$label" ] || fail "the files are in place, but the card is named \"$found\" instead of $label"
    fi
    echo "Filled $1"
}

create_image() {
    ! [ -e "$1" ] || fail "$1 already exists"
    # Next to the image: /tmp is often in memory.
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

for file in rdbg.exe rdbg rdbg-wayland; do
    [ -f "$agents/$file" ] || fail "$agents/$file is missing; build it with rdbg/build.sh"
done

[ -f "$rescue" ] || fail "$rescue is missing; build it with rescue/build.sh"

if [ $# -eq 1 ] && [ "${1#-}" = "$1" ]; then
    fill_directory "$1"
elif [ $# -eq 2 ] && [ "$1" = --image ]; then
    create_image "$2"
else
    fail "usage: make_card.sh DIRECTORY | --image FILE"
fi
