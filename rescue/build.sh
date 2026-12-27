#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dist=$here/../dist/rescue
parts=$(mktemp -d)
trap 'rm -rf "$parts"' EXIT
for system in amd64 386; do
    docker build --pull --platform "linux/$system" --target parts --output "$parts/$system" \
        --build-context agent="$here/../dist/agents" --build-context brand="$here/../brand" \
        --build-context fonts="$here/../app/assets/fonts" "$@" "$here"
done
rm -rf "$dist"
docker build --pull --build-context systems="$parts" --output "$dist" "$@" "$here"
ls -lh "$dist"
