#!/bin/sh
set -eu

id=dev.gnm.rdbg_app
app=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
entry=$data/applications/$id.desktop

if [ "${1:-}" = --remove ]; then
    rm -f "$entry" "$data"/icons/hicolor/*/apps/"$id".png "$data"/icons/hicolor/scalable/apps/"$id".svg
    echo "Removed rdbg from the menu"
    exit
fi

mkdir -p "$data/applications" "$data/icons"
cp -r "$app/icons/hicolor" "$data/icons/"
cat > "$entry" <<ENTRY
[Desktop Entry]
Type=Application
Name=rdbg
Comment=Control the PC that the rdbg dongle is plugged into
Exec="$app/rdbg_app"
Icon=$id
Terminal=false
Categories=System;RemoteAccess;
StartupWMClass=$id
ENTRY
touch "$data/icons/hicolor"
echo "Added rdbg to the menu"
