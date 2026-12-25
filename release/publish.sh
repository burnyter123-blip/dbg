#!/bin/sh
# Makes a release with all files of the given directories:
#   TOKEN=… SERVER=https://git.example.org REPOSITORY=owner/name release/publish.sh v0.1.0 dist/firmware dist/sdcard
# The tag must be on the server. Forgejo and GitHub only differ in how files are uploaded.
set -eu

tag=$1
shift
case $SERVER in
https://github.com) api=https://api.github.com/repos/$REPOSITORY ;;
*) api=$SERVER/api/v1/repos/$REPOSITORY ;;
esac

# The token goes through standard input, so that it is not in the list of processes.
call() { printf 'header = "Authorization: token %s"\n' "$TOKEN" | curl -fsS --config - "$@"; }
json='Content-Type: application/json'

version=$(sed -n 's/^ *"version": "\(.*\)".*/\1/p' dist/firmware/firmware.json)
if [ "v$version" != "$tag" ]; then
    echo "The tag is $tag, but the firmware says $version." >&2
    exit 1
fi

# A draft until all files are there, so that nobody gets half a release.
id=$(call -H "$json" -d "{\"tag_name\": \"$tag\", \"name\": \"$tag\", \"draft\": true}" "$api/releases" |
    grep -oE '"id": *[0-9]+' | head -n 1 | grep -oE '[0-9]+')
trap 'echo "The draft $id is incomplete. Delete it before you try again." >&2' EXIT

for directory; do
    for path in "$directory"/*; do
        file=$(basename "$path")
        echo "Uploading $file"
        if [ "$SERVER" = https://github.com ]; then
            call -o /dev/null -H 'Content-Type: application/octet-stream' -X POST -T "$path" \
                "https://uploads.github.com/repos/$REPOSITORY/releases/$id/assets?name=$file"
        else
            call -o /dev/null -F "attachment=@$path" "$api/releases/$id/assets?name=$file"
        fi
    done
done
call -o /dev/null -X PATCH -H "$json" -d '{"draft": false}' "$api/releases/$id"
trap - EXIT
echo "$tag is published."
