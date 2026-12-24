#!/bin/sh
# Adds the app to the menu of the desktop, with its icon, for the current user.
#
#   add-to-menu.sh             add it; run it again after moving the app
#   add-to-menu.sh --remove    remove it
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
# Some desktops only look at the icons again when the directory changes.
touch "$data/icons/hicolor"
echo "Added rdbg to the menu"
