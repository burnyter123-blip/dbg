# What the tools of the rescue system share.
#
# Every check tells its results with emit. As text they are for people and
# Claude. With RESCUE_FIELDS set they are lines of a kind and its fields, which
# the interface on the first screen and the app read, see tell.

bold=$'\e[1;37m' dim=$'\e[90m' good=$'\e[32m' warn=$'\e[33m' bad=$'\e[31m' plain=$'\e[0m'
# Tests set these.
run=${RESCUE_STATE:-/run/rescue} shared=${RESCUE_SHARED:-/usr/local/share/rescue} sys=${RESCUE_SYS:-/sys}
[ -t 1 ] || bold='' dim='' good='' warn='' bad='' plain=''

# One line for a program: a kind and its fields with tabs in between. In them \
# is \\, a line break \n and a tab \t, as in copy.c.
tell() {
    local field line=$1
    shift
    for field in "$@"; do
        field=${field//\\/\\\\}
        field=${field//$'\n'/\\n}
        line+=$'\t'${field//$'\t'/\\t}
    done
    printf '%s\n' "$line"
}

# The color of a state in text.
shade() {
    case $1 in
        good) printf %s "$good" ;;
        care) printf %s "$warn" ;;
        fail) printf %s "$bad" ;;
    esac
}

fact() { printf '  %s%-15s%s %s\n' "$dim" "$1" "$plain" "$2"; }

# KIND and its fields:
#   part NAME MORE ICON                      what follows belongs to it
#   row|good|care|fail NAME VALUE            a fact, and how it is
#   meter NAME VALUE PERCENT STATE MEANING   a bar, or none without PERCENT
#   scale NAME VALUE PERCENT                 a bar to compare the others with
#   condition PERCENT STATE TEXT MEANING     how a disk is, as a small ring
#   map NAME BYTES / piece NAME BYTES KIND WORDS USED LABEL
#                                            a disk and its partitions; KIND is
#                                            windows, linux, data, boot, locked,
#                                            other or free, USED is in percent
#   hop NAME STATE VALUE                     a stop on the way to the internet
#   entry NUMBER NAME STATE TEXT             of a list with an order
#   group NAME COUNT STATE MEANING           messages of one kind
#   event WHEN STATE TITLE TEXT MEANING      on a line of time, the newest first
#   progress PERCENT TEXT                    only the newest one counts
#   score NUMBER STATE TEXT ADVICE CHECKED / segment NAME SIZE STATE TEXT MODULE COST
#                                            see score.sh
#   more NAME / raw NAME VALUE               values that only appear when asked for
#   line TEXT, hint TEXT, title TEXT
emit() {
    if [ -n "${RESCUE_FIELDS-}" ]; then
        tell "$@"
        return
    fi
    case $1 in
        title) printf '\n%s%s%s\n' "$bold" "$2" "$plain" ;;
        part) printf '\n  %s%s%s  %s\n' "$bold" "$2" "$plain" "$3" ;;
        good | care | fail) fact "$2" "$(shade "$1")$3$plain" ;;
        row) fact "$2" "$3" ;;
        scale) fact "$2" "$dim$3$plain" ;;
        meter) fact "$2" "$(shade "$5")$3$plain${6:+  $dim$6$plain}" ;;
        condition) fact Condition "$(shade "$3")$4$plain${5:+. $5}" ;;
        piece) fact "${2:--}" "$5${6:+, $6% used}${7:+, $7}" ;;
        hop) fact "$2" "$(shade "$3")${4:-not looked at}$plain" ;;
        entry) printf '  %s%2s.%s %s%s\n' "$dim" "$2" "$plain" "$3" "${5:+  $dim$5$plain}" ;;
        group) printf '\n  %s%s%s, %s times  %s\n' "$(shade "$4")" "$2" "$plain" "$3" "$dim$5$plain" ;;
        event) printf '  %s%-15s%s %s%s%s%s%s\n' "$dim" "$2" "$plain" "$(shade "$3")" "$4" "$plain" "${5:+, $5}" "${6:+
                  $dim$6$plain}" ;;
        score) printf '  %s%s%s  %s%s\n  %s%s%s\n' "$(shade "$3")" "${2:+$2 of 100}" "$plain" "$4" "${5:+. $5}" "$dim" "${6-}" "$plain" ;;
        segment) fact "$2" "$(shade "$4")$([ "${7:-0}" = 0 ] || echo "-$7  ")$5$plain" ;;
        more) printf '\n  %s%s%s\n' "$dim" "$2" "$plain" ;;
        raw) printf '  %s%-34s%s %s\n' "$dim" "$2" "$plain" "$3" ;;
        line) printf '  %s\n' "$2" ;;
        hint) printf '\n  %s%s%s\n' "$dim" "$2" "$plain" ;;
    esac
}
title() { emit title "$1"; }
row() { [ -z "${2// /}" ] || emit row "$1" "$2"; }
okay() { emit good "$1" "$2"; }
care() { emit care "$1" "$2"; }
fail() { emit fail "$1" "$2"; }
# The result in one line for the start page: good, care, fail or row, the line,
# and what to do.
summary() { [ -z "${RESCUE_FIELDS-}" ] || tell "summary-$1" "$2" "${3-}"; }
# Passes on lines of fields that another program wrote.
emit_all() {
    local fields
    while IFS= read -r line; do
        mapfile -t -d $'\t' fields <<<"$line"
        fields[-1]=${fields[-1]%$'\n'}
        emit "${fields[@]}"
    done
}

# What a check says about one area of the PC, for the score, see score.sh:
# judge AREA COST STATE TEXT ADVICE
judge() {
    mkdir -p "$run/score"
    printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "${5-}" >"$run/score/$1.new" && mv "$run/score/$1.new" "$run/score/$1"
}

# The dongle, or another USB drive that this system was started from.
is_dongle() {
    udevadm info --query=property "$1" | grep -qx ID_VENDOR_ID=303a || lsblk -nro LABEL "$1" | grep -qx RDBG-RESCUE
}
# The disks of this PC, without the dongle and what lives in memory. Their order
# gives them their numbers; those on USB come last, because they come and go.
disks() {
    lsblk -dnpo NAME,TYPE,TRAN,SIZE | awk '
        $2 != "disk" || $NF == "0B" || $1 ~ /zram|loop/ {next}
        $3 == "usb" {last = last $1 "\n"; next}
        {print $1}
        END {printf "%s", last}' | while read -r disk; do
        is_dongle "$disk" || echo "$disk"
    done
}
size_words() { sed -E 's/^ *([0-9.]+)([KMGT])$/\1 \2B/' <<<"$1"; }
disk_name() { echo "$(lsblk -dno MODEL "$1" | sed 's/ *$//'), $(size_words "$(lsblk -dno SIZE "$1")")"; }
system_name() {
    case $1 in
        vfat) echo FAT ;;
        exfat) echo exFAT ;;
        ntfs) echo NTFS ;;
        BitLocker) echo "BitLocker, locked" ;;
        crypto_LUKS) echo "LUKS, locked" ;;
        LVM2_member) echo LVM ;;
        linux_raid_member) echo RAID ;;
        -) echo "nothing known" ;;
        *) echo "$1" ;;
    esac
}

# All partitions and other volumes: device, number of its disk, size, file
# system, label, and whether it can be opened: readable, locked or other.
volumes() {
    number=0
    for disk in $(disks); do
        number=$((number + 1))
        lsblk -nrpo NAME,TYPE,SIZE,FSTYPE,LABEL "$disk" | while IFS=' ' read -r device type size system label; do
            [ "$type" = disk ] && [ -z "$system" ] && continue
            case $system in
                BitLocker | crypto_LUKS) state=locked ;;
                ext[234] | xfs | btrfs | f2fs | ntfs | vfat | exfat | iso9660 | udf | hfsplus) state=readable ;;
                *) state=other ;;
            esac
            # lsblk writes a space and what is not a letter as \x and a number.
            label=$(printf '%b' "$label" | tr -d '[:cntrl:]')
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$device" "$number" "$(size_words "$size")" "${system:--}" "${label:--}" "$state"
        done
    done
}

# Volumes of LVM appear only when they are asked for, and only to be read.
show_volume_groups() {
    vgs --noheadings -o vg_name 2>/dev/null | while read -r group; do
        vgchange -qq -ay --config "activation { read_only_volume_list = [ \"$group\" ] }" "$group" >/dev/null 2>&1
    done
    udevadm settle -t 5
}

# How full a volume is, in percent. It gets a place of its own, so that it does
# not get in the way of someone who has opened it.
used_part() {
    local place
    place=$(timeout -k 2 15 bash -c '. "$0"; volume_places=$1 open_volume "$2"' "${BASH_SOURCE[0]}" "$run/used" "$1") || return
    [ -n "$place" ] || return
    df --output=pcent "$place" 2>/dev/null | tr -dc 0-9
    umount "$place" 2>/dev/null
}

# Mounts a volume to read it and tells where. The kernel cannot write to it,
# because it only gets a read-only loop device, and no journal is replayed.
open_volume() {
    place=${volume_places:-$run}/${1##*/}
    if mountpoint -q "$place"; then echo "$place"; return; fi
    mkdir -p "$place"
    device=$(losetup --find --show --read-only "$1") || return
    case $(lsblk -dno FSTYPE "$1") in
        ext*) set -- -o ro,noload ;;
        xfs | f2fs) set -- -o ro,norecovery ;;
        btrfs) set -- -o ro,rescue=nologreplay ;;
        ntfs) set -- -t ntfs-3g -o ro ;;
        vfat) set -- -o ro,utf8 ;;
        exfat) set -- -o ro,iocharset=utf8 ;;
        *) set -- -o ro ;;
    esac
    # In a scope of its own, because ntfs-3g is a program that has to stay when
    # the agent or the interface ends.
    systemd-run --scope --quiet --collect mount "$@" "$device" "$place" 2>/run/rescue/mount-error
    status=$?
    # It stays until the volume is closed.
    losetup --detach "$device"
    [ "$status" = 0 ] && echo "$place"
}
# What a person has opened to look for files stays open.
close_volume() { [ -e "/run/rescue/${1##*/}.kept" ] || umount "/run/rescue/${1##*/}" 2>/dev/null; }

# Reads a secret into the variable named by $1, from the one-time pipe that
# "rescue-share key" made (path in $2), or from the terminal when $2 is empty.
# The secret never becomes an argument, so it is in no command line or log.
read_secret() {
    case $2 in
        '') IFS= read -rs "$1" ;;
        /run/rescue-key.*/key)
            IFS= read -r -t 20 "$1" <>"$2"
            local got=$?
            rm -rf "${2%/key}"
            return $got
            ;;
        *) return 1 ;;
    esac
}
