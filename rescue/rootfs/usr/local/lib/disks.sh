# What a disk tells about its health, and what lies on it, for rescue and
# rescue-clone. It needs rescue.sh.

# What a disk says, in the form that disk-health.awk reads.
smart_values() {
    local values
    values=$(smartctl --json=g -iHA "$1" 2>/dev/null)
    case $values in
        *smart_status.passed* | *smart_attributes* | *nvme_smart_health*) ;;
        *)
            # Some USB cases pass it on only when asked in this way.
            [ "$(lsblk -dno TRAN "$1")" = usb ] && values=$(smartctl --json=g -d sat -iHA "$1" 2>/dev/null)
            ;;
    esac
    printf '%s\n' "$values"
}

# The partitions of a disk in their order, and the gaps between them: NAME, BYTES,
# KIND, FILE SYSTEM, LABEL, what it is for.
partitions() {
    lsblk -bnrpo NAME,TYPE,START,SIZE,FSTYPE,LABEL,PARTTYPENAME "$1" | sort -s -t' ' -k3,3n | awk -F'[ ]' -v total="$2" '
        function gap(from, to) {if (to - from > total / 200 && to - from > 100000000) print "-\t" to - from "\tfree\t-\t-"}
        function kind_of(files, type) {
            if (files ~ /BitLocker|crypto_LUKS/) return "locked"
            if (type ~ /EFI|BIOS|reserved|recovery|boot/) return "boot"
            if (files == "ntfs") return "windows"
            if (files ~ /^(ext[234]|xfs|btrfs|f2fs|swap|LVM2_member|linux_raid_member)$/) return "linux"
            return files == "" ? "other" : "data"
        }
        function use_of(type) {return type ~ /EFI|BIOS boot/ ? "starts the PC" : type ~ /reserved/ ? "reserved by Windows" : type ~ /recovery/ ? "repairs Windows" : ""}
        $2 == "disk" {whole = $5 == "" ? "" : $1 "\t" $4 "\t" kind_of($5, "") "\t" $5 "\t" ($6 == "" ? "-" : $6); next}
        # The frame of old partition tables around other partitions.
        $2 == "part" && $4 > 2048 && !seen[$1]++ {
            parts++; begin = $3 * 512
            gap(end, begin); if (begin + $4 > end) end = begin + $4
            print $1 "\t" $4 "\t" kind_of($5, $7) "\t" ($5 == "" ? "-" : $5) "\t" ($6 == "" ? "-" : $6) "\t" use_of($7)
        }
        END {if (parts) gap(end, total); else if (whole != "") print whole; else print "-\t" total "\tfree\t-\t-"}'
}
bytes_words() { numfmt --to=iec --format=%.1f "$1" | sed -E 's/\.0//; s/([KMGT])$/ \1B/'; }

show_map() {
    local disk=$1 total readable=1
    total=$(lsblk -bdno SIZE "$disk" | tr -d ' ')
    # Reading more than needed can be the end of a disk that fails.
    if smartctl --json=g -H "$disk" 2>/dev/null | grep -q 'smart_status.passed = false'; then readable=; fi
    emit map "$(disk_name "$disk")" "$total"
    while IFS=$'\t' read -r device size kind system label use; do
        [ "$label" = - ] && label= || label=$(printf '%b' "$label" | tr -d '[:cntrl:]')
        used=
        case $system in ext[234] | xfs | btrfs | f2fs | ntfs | vfat | exfat | hfsplus) [ -z "$readable" ] || used=$(used_part "$device") ;; esac
        if [ $kind = free ]; then words="Free, $(bytes_words "$size")"; else words="$(system_name "$system"), $(bytes_words "$size")"; fi
        [ -z "$use" ] || { [ "$system" = - ] && words="${use^}, $(bytes_words "$size")" || words+=", $use"; }
        case $kind in windows | linux | data | locked) volumes=$((volumes + 1)) ;; esac
        [ $kind = locked ] && locked=$((locked + 1))
        [ "$device" = - ] && device=
        emit piece "${device##*/}" "$size" "$kind" "$words" "$used" "$label"
    done < <(partitions "$disk" "$total")
    [ -n "$readable" ] || emit hint "This disk is failing. How full its volumes are was not read, to spare it."
}
