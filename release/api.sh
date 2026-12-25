case $SERVER in
https://github.com) api=https://api.github.com/repos/$REPOSITORY ;;
*) api=$SERVER/api/v1/repos/$REPOSITORY ;;
esac

call() { printf 'header = "Authorization: token %s"\n' "$TOKEN" | curl -fsS --config - "$@"; }

release_id() { grep -oE '"id": *[0-9]+' | head -n 1 | grep -oE '[0-9]+'; }

upload() {
    file=$(basename "$2")
    echo "Uploading $file"
    if [ "$SERVER" = https://github.com ]; then
        call -o /dev/null -H 'Content-Type: application/octet-stream' -X POST -T "$2" \
            "https://uploads.github.com/repos/$REPOSITORY/releases/$1/assets?name=$file"
    else
        call -o /dev/null -F "attachment=@$2" "$api/releases/$1/assets?name=$file"
    fi
}
