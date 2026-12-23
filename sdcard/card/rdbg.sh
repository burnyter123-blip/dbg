#!/bin/sh
# Starts the rdbg agent from this drive in a visible terminal window.
#
#   sh rdbg.sh            as the current user
#   sh rdbg.sh --admin    as root, after the password prompt
#
# Nothing is copied to the PC. A password prompt is always answered by the
# person at the PC.

directory=$(cd "$(dirname "$0")" && pwd)
# VFAT drives are usually mounted with "showexec": only files named .exe, .com
# or .bat can be started. This is a Linux program despite its name.
agent=$directory/rdbg-linux.com

open_terminal() {
    for terminal in "x-terminal-emulator -e" "konsole -e" "gnome-terminal --" "ptyxis --" "kgx --" \
        "xfce4-terminal -x" xdg-terminal-exec "xterm -e"; do
        if command -v "${terminal%% *}" >/dev/null; then
            # The options in $terminal are separate words.
            exec $terminal sh "$directory/rdbg.sh" --in-terminal "$@"
        fi
    done
    echo "rdbg: no terminal program found" >&2
    exit 1
}

as_root() {
    if command -v pkexec >/dev/null; then
        pkexec "$@"
    else
        sudo "$@"
    fi
}

find_port() {
    for tty in /sys/class/tty/ttyACM*; do
        if [ "$(cat "$tty/device/../idVendor" "$tty/device/../idProduct" 2>/dev/null)" = "303a
4007" ]; then
            echo "/dev/${tty##*/}"
            return
        fi
    done
}

run_agent() {
    if ! [ -x "$agent" ]; then
        echo "This PC does not allow programs to run from $directory:"
        findmnt -no OPTIONS --target "$directory"
        echo "The agent was not started, and nothing was copied to the PC."
        return
    fi
    if [ "$1" = --admin ]; then
        echo "The agent will run as root. Please confirm with your password."
        # pkexec and sudo do not pass these on, and the agent needs them to see
        # the screen.
        set -- --serial
        [ -z "$DISPLAY" ] || set -- "$@" --display "$DISPLAY"
        [ -z "$XAUTHORITY" ] || set -- "$@" --xauthority "$XAUTHORITY"
        as_root "$agent" "$@"
        return
    fi
    port=$(find_port)
    if [ -z "$port" ]; then
        echo "The serial port of the dongle was not found."
        return
    fi
    if ! [ -r "$port" ] || ! [ -w "$port" ]; then
        echo "$(id -un) may not use $port. Please allow it with your password."
        echo "This ends when the dongle is unplugged."
        as_root chown "$(id -un)" "$port" || return
    fi
    "$agent" --serial
}

# A function is read completely before it runs, so the script does not need the
# drive any more when the dongle is unplugged.
main() {
    if [ "$1" != --in-terminal ]; then
        open_terminal "$@"
    fi
    shift
    # Do not keep the drive busy.
    cd /
    run_agent "$@"
    echo "Press Enter to close this window."
    read -r _
    exit
}

main "$@"
