# What the tools share that write to a USB disk or a network share: rescue-files,
# rescue-share and rescue-clone. It needs rescue.sh.

target=/run/rescue-target
shares=/run/rescue-shares

refuse() { tell error "$1"; exit 1; }

disk_of() { lsblk -nsrpo NAME,TYPE "$1" 2>/dev/null | awk '$2 == "disk" {print $1; exit}'; }

# Volumes as lines: volume, device, name, what it is, state.
tell_volume() {
    local name=$5
    [ "$name" = - ] && name=${1##*/}
    tell volume "$1" "$name" "$(system_name "$4"), $3, disk $2" "$6"
}

# A volume may be written to only if it is on a USB disk, not on the dongle, and
# not on the disk that is being rescued.
may_be_target() {
    local disk
    disk=$(disk_of "$1")
    [ -n "$disk" ] && [ "$disk" != "$(disk_of "$2")" ] && ! is_dongle "$disk" &&
        [ "$(lsblk -dno TRAN "$disk")" = usb ] && [ "$(lsblk -dno RO "$1" | tr -d ' ')" = 0 ]
}

show_target_volumes() {
    volumes | while IFS=$'\t' read -r device number size system label state; do
        [ "$state" = readable ] && may_be_target "$device" "$1" &&
            tell_volume "$device" "$number" "$size" "$system" "$label" "$state"
    done
}

# A person may have opened it to look into it.
forget_volume() {
    umount "/run/rescue/${1##*/}" 2>/dev/null
    rm -f "/run/rescue/${1##*/}.kept"
}

mount_target() {
    forget_volume "$1"
    case $(lsblk -dno FSTYPE "$1") in
        vfat) mount -o rw,utf8 "$1" $target ;;
        exfat) mount -o rw,iocharset=utf8 "$1" $target ;;
        ntfs) mount -t ntfs-3g "$1" $target ;;
        *) mount "$1" $target ;;
    esac
}

# Mounts a USB volume to write to it, or refuses.
take_target() {
    mkdir -p $target
    mountpoint -q $target && refuse "Another copy is running. Wait for its end."
    may_be_target "$1" "$2" || refuse "This disk cannot be the target. Choose a USB disk, but not the dongle or the disk with the files."
    findmnt -n "$1" >/dev/null && refuse "This disk is in use. Unmount it first."
    mount_target "$1" 2>/run/rescue/mount-error || refuse "The disk cannot be opened. If it comes from Windows, eject it there first."
}

# An address is always written as //server/share or server:/path.
share_address() {
    address=${1//\\//}
    address=${address#smb:}
    echo "${address%/}"
}

# Where an open share can be read.
share_place() {
    for file in $shares/*.address; do
        [ -e "$file" ] && [ "$(cat "$file")" = "$(share_address "$1")" ] && mountpoint -q "${file%.address}" &&
            echo "${file%.address}" && return
    done
    return 1
}
