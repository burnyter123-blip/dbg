#!/bin/sh
set -eu

api=https://api.github.com/repos/$REPOSITORY

call() { printf 'header = "Authorization: token %s"\n' "$TOKEN" | curl -fsS --config - "$@"; }

release_id() { grep -oE '"id": *[0-9]+' | head -n 1 | grep -oE '[0-9]+'; }

upload() {
    file=$(basename "$2")
    echo "Uploading $file"
    call -o /dev/null -H 'Content-Type: application/octet-stream' -X POST -T "$2" \
        "https://uploads.github.com/repos/$REPOSITORY/releases/$1/assets?name=$file"
}

tag=$1
shift
json='Content-Type: application/json'

version=$(sed -n 's/^ *"version": "\(.*\)".*/\1/p' dist/firmware/firmware.json)
if [ "v$version" != "$tag" ]; then
    echo "The tag is $tag, but the firmware says $version." >&2
    exit 1
fi

id=$(call -H "$json" -d "{\"tag_name\": \"$tag\", \"name\": \"$tag\", \"draft\": true}" "$api/releases" | release_id)
trap 'echo "The draft $id is incomplete. Delete it before you try again." >&2' EXIT

for directory; do
    for path in "$directory"/*; do
        upload "$id" "$path"
    done
done
call -o /dev/null -X PATCH -H "$json" -d '{"draft": false}' "$api/releases/$id"
trap - EXIT
echo "$tag is published."
