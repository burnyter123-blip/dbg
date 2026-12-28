target=/run/rescue-target
shares=/run/rescue-shares

tell_volume() {
    local name=$5
    [ "$name" = - ] && name=${1##*/}
    tell volume "$1" "$name" "$(system_name "$4"), $3, disk $2" "$6"
}

show_volumes() {
    show_volume_groups
    volumes | while IFS=$'\t' read -r device number size system label state; do
        case $system in swap | LVM2_member | linux_raid_member) continue ;; esac
        tell_volume "$device" "$number" "$size" "$system" "$label" "$state"
    done
}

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

take_target() {
    mkdir -p $target
    mountpoint -q $target && refuse "Another copy is running. Wait for its end."
    may_be_target "$1" "$2" || refuse "This disk cannot be the target. Choose a USB disk, but not the dongle or the disk with the files."
    findmnt -n "$1" >/dev/null && refuse "This disk is in use. Unmount it first."
    mount_target "$1" 2>/run/rescue/mount-error || refuse "The disk cannot be opened. If it comes from Windows, eject it there first."
}

new_folder() {
    local number=1
    folder="$1/$2"
    while ! mkdir "$folder" 2>/dev/null; do
        [ -e "$folder" ] || return 1
        number=$((number + 1))
        folder="$1/$2 $number"
    done
}
let_go() {
    [ "$place" != $target ] || umount $target 2>/dev/null
    [ -z "${from-}" ] || losetup --detach "$from" 2>/dev/null
}
open_target() {
    to=$2 place=$target
    if [ -b "$to" ]; then
        take_target "$to" "$1"
    else
        case $to in /dev/*) refuse "The disk is gone. Plug it in again." ;; esac
        place=$(share_place "$to") || refuse "This share is not open. Open it first."
    fi
    trap let_go EXIT
    new_folder "$place" "$3" || refuse "The target cannot be written. Is it write-protected?"
    tell folder "${folder##*/}" "$to"
}
close_target() {
    [ ! -b "$to" ] || umount $target || refuse "The target is still busy. Wait a minute before you unplug it."
}

share_address() {
    address=${1//\\//}
    address=${address#smb:}
    echo "${address%/}"
}

share_place() {
    for file in $shares/*.address; do
        [ -e "$file" ] && [ "$(cat "$file")" = "$(share_address "$1")" ] && mountpoint -q "${file%.address}" &&
            echo "${file%.address}" && return
    done
    return 1
}
