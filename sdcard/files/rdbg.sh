#!/bin/sh
# Starts the rdbg agent from this drive, always visibly.
#
#   sh rdbg.sh            in a new terminal window, as the current user
#   sh rdbg.sh --here     in this terminal or on this console
#   ... --admin           as root, after the password prompt
#
# Nothing is copied to the PC. A password prompt is always answered by the
# person at the PC. Runs in any POSIX shell with coreutils or BusyBox.

directory=$(cd "$(dirname "$0")" && pwd)
# VFAT drives are usually mounted with "showexec": only files named .exe, .com
# or .bat can be started. This is a Linux program despite its name.
agent=$directory/rdbg-linux.com

# Every line is a program and the option before a command and its arguments.
terminals="x-terminal-emulator -e
xdg-terminal-exec
konsole -e
gnome-terminal --
ptyxis --
kgx --
xfce4-terminal -x
mate-terminal -x
qterminal -e
cosmic-term -e
io.elementary.terminal -x
deepin-terminal -e
tilix -e
terminator -x
lxterminal -e
foot
alacritty -e
kitty
ghostty -e
wezterm start --
roxterm -e
terminology -e
urxvt -e
st -e
xterm -e"

open_terminal() {
    while read -r terminal; do
        if command -v "${terminal%% *}" >/dev/null; then
            # The options in $terminal are separate words.
            exec $terminal sh "$directory/rdbg.sh" --in-terminal "$@" </dev/null
        fi
    done <<END
$terminals
END
    echo "rdbg: no terminal program found" >&2
    exit 1
}

as_root() {
    if [ "$(id -u)" = 0 ]; then
        "$@"
        return
    fi
    for tool in pkexec sudo doas run0; do
        path=$(command -v $tool) || continue
        # Some systems have a pkexec that cannot work. run0 needs no such right.
        if [ -u "$path" ] || [ $tool = run0 ]; then
            $tool "$@"
            return
        fi
    done
    echo "This PC has no pkexec, sudo, doas or run0 that works."
    return 1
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
    if [ "$(uname -m)" != x86_64 ]; then
        echo "The agent needs a 64-bit PC (x86_64). This one is $(uname -m)."
        return
    fi
    if ! [ -x "$agent" ]; then
        echo "This PC does not allow programs to run from $directory:"
        grep -F " $directory " /proc/mounts
        echo "The agent was not started, and nothing was copied to the PC."
        return
    fi
    if [ "$1" = --admin ]; then
        [ "$(id -u)" = 0 ] || echo "The agent will run as root. Please confirm with your password."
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
    case $1 in
    --in-terminal | --here) mode=$1 ;;
    *) open_terminal "$@" ;;
    esac
    shift
    # Do not keep the drive busy.
    cd /
    # Ctrl+C ends the agent, not this script.
    trap : INT
    run_agent "$@"
    if [ "$mode" = --in-terminal ]; then
        echo "Press Enter to close this window."
        read -r _
    fi
    exit
}

main "$@"
