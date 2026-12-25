#!/bin/sh
set -eu
. "$(dirname "$0")/api.sh"

tag=$1
shift
id=$(call "$api/releases/tags/$tag" | release_id)
for path; do
    upload "$id" "$path"
done
