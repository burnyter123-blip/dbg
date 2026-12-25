#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
docker build --build-context agent="$here/../dist/agents" --build-context brand="$here/../brand" \
    --build-context fonts="$here/../app/assets/fonts" --output "$here/../dist/rescue" "$@" "$here"
ls -lh "$here/../dist/rescue"
