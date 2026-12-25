#!/bin/sh
# Builds dist/rescue/rescue.img, the drive image of the dongle's rescue mode:
# a small Debian that loads into memory and starts the agent as root.
# make_card.sh puts it on the SD card. Needs docker with buildx, and the agent
# from release/agents.sh. Options go to docker build: --no-cache fetches the current
# packages of Debian.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
docker build --build-context agent="$here/../dist/agents" --build-context brand="$here/../brand" \
    --build-context fonts="$here/../app/assets/fonts" --output "$here/../dist/rescue" "$@" "$here"
ls -lh "$here/../dist/rescue"
