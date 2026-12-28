short_name() {
    name=$(value_of "$1" MODEL)
    echo "${name:-Disk $(disk_number "$1")}"
}
clear_name() {
    name=$(value_of "$1" MODEL)
    echo "${name:-Disk $(disk_number "$1")}${name:+ (disk $(disk_number "$1"))}"
}
disk_detail() {
    connection=$(value_of "$1" TRAN) serial=$(value_of "$1" SERIAL)
    echo "$(bytes_words "$(value_of "$1" SIZE)"), disk $(disk_number "$1")$([ "$connection" = usb ] && echo " on USB")${serial:+, serial number $serial}"
}
tell_disk() { tell disk "$1" "$(short_name "$1")" "$(disk_detail "$1")"; }

other_mounts() {
    lsblk -nrpo NAME "$1" | while read -r device; do
        loops=$(losetup -nO NAME -j "$device")
        for used in $device $loops; do findmnt -rno TARGET -S "$used"; done
    done | grep -v '^/run/rescue/'
}
is_in_use() {
    [ -n "$(other_mounts "$1")" ] || grep -qE "^${1}(p?[0-9]+)? " /proc/swaps || lsblk -nro TYPE,RO "$1" | grep -qvE '^(disk|part) |^lvm 1$'
}
put_away() {
    lsblk -nrpo NAME "$1" | while read -r device; do forget_volume "$device"; done
    lsblk -nrpo NAME,TYPE,RO "$1" | awk '$2 == "lvm" && $3 == 1 {print $1}' | sort -u | xargs -r lvchange -qq -an >/dev/null 2>&1
    udevadm settle -t 5
}

not_a_target() {
    if [ "$(value_of "$1" RO)" != 0 ]; then
        echo "$(clear_name "$1") is write-protected."
    elif is_in_use "$1"; then
        echo "$(clear_name "$1") is in use: a volume of it is mounted, or it belongs to LVM or a RAID that is active."
    fi
}

offer_disk() {
    local why
    why=$(not_a_target "$1")
    if [ -n "$why" ]; then tell note "$why"; else tell_disk "$1"; fi
}
clear_start() {
    put_away "$1"
    [ -z "$(not_a_target "$1")" ] && ! lsblk -nro TYPE "$1" | grep -qvE '^(disk|part)$' ||
        refuse "The $2 is in use now. Nothing was changed."
    wipefs -qaf "$1" >/dev/null 2>&1
    dd if=/dev/zero of="$1" bs=1M count=1 conv=fsync status=none 2>/dev/null || return 1
    blockdev --rereadpt "$1" 2>/dev/null
    return 0
}

fault_of() {
    smart_values "$1" | awk -f "$shared/disk-health.awk" | awk -F'\t' '$1 == "verdict" && $2 >= 25 {print $4}'
}
