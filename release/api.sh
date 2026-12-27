api=https://api.github.com/repos/$REPOSITORY

call() { printf 'header = "Authorization: token %s"\n' "$TOKEN" | curl -fsS --config - "$@"; }

release_id() { grep -oE '"id": *[0-9]+' | head -n 1 | grep -oE '[0-9]+'; }

upload() {
    file=$(basename "$2")
    echo "Uploading $file"
    call -o /dev/null -H 'Content-Type: application/octet-stream' -X POST -T "$2" \
        "https://uploads.github.com/repos/$REPOSITORY/releases/$1/assets?name=$file"
}
