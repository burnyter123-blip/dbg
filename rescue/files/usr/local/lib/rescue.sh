# What the tools of the rescue system share.
#
# Every tool tells its results with emit. As text they are for people, the app
# and Claude. With RESCUE_FIELDS set they are lines of KIND, NAME and VALUE with
# tabs in between, which the interface on the first screen reads.

bold=$'\e[1;37m' dim=$'\e[90m' good=$'\e[32m' warn=$'\e[33m' bad=$'\e[31m' plain=$'\e[0m'
[ -t 1 ] || bold='' dim='' good='' warn='' bad='' plain=''

emit() {
    if [ -n "${RESCUE_FIELDS-}" ]; then
        printf '%s\t%s\t%s\n' "$1" "${2//$'\t'/ }" "${3-}"
        return
    fi
    case $1 in
        title) printf '\n%s%s%s\n' "$bold" "$2" "$plain" ;;
        part) printf '\n  %s%s%s  %s\n' "$bold" "$2" "$plain" "$3" ;;
        good) printf '  %s%-15s%s %s\n' "$dim" "$2" "$plain" "$good$3$plain" ;;
        care) printf '  %s%-15s%s %s\n' "$dim" "$2" "$plain" "$warn$3$plain" ;;
        fail) printf '  %s%-15s%s %s\n' "$dim" "$2" "$plain" "$bad$3$plain" ;;
        row) printf '  %s%-15s%s %s\n' "$dim" "$2" "$plain" "$3" ;;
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
summary() { [ -z "${RESCUE_FIELDS-}" ] || printf 'summary-%s\t%s\t%s\n' "$1" "$2" "${3-}"; }
# Passes on lines of fields that another program wrote.
emit_all() {
    while IFS= read -r line; do
        rest=${line#*$'\t'}
        emit "${line%%$'\t'*}" "${rest%%$'\t'*}" "${rest#*$'\t'}"
    done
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
            printf '%b\n' "$device\t$number\t$(size_words "$size")\t${system:--}\t${label:--}\t$state"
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

# Mounts a volume to read it and tells where. The kernel cannot write to it,
# because it only gets a read-only loop device, and no journal is replayed.
open_volume() {
    place=/run/rescue/${1##*/}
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
    mount "$@" "$device" "$place" 2>/run/rescue/mount-error
    status=$?
    # It stays until the volume is closed.
    losetup --detach "$device"
    [ "$status" = 0 ] && echo "$place"
}
close_volume() { umount "/run/rescue/${1##*/}" 2>/dev/null; }
