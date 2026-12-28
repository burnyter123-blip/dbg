bold=$'\e[1;37m' dim=$'\e[90m' good=$'\e[32m' warn=$'\e[33m' bad=$'\e[31m' plain=$'\e[0m'
run=${RESCUE_STATE:-/run/rescue} shared=${RESCUE_SHARED:-/usr/local/share/rescue} sys=${RESCUE_SYS:-/sys}
mkdir -p "$run"
[ -t 1 ] || bold='' dim='' good='' warn='' bad='' plain=''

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
refuse() { tell error "$1"; exit 1; }
step() { tell step "$1"; }

shade() {
    case $1 in
        good) printf %s "$good" ;;
        care) printf %s "$warn" ;;
        fail) printf %s "$bad" ;;
    esac
}

fact() { printf '  %s%-15s%s %s\n' "$dim" "$1" "$plain" "$2"; }

emit() {
    if [ -n "${RESCUE_FIELDS-}" ]; then
        tell "$@"
        return
    fi
    case $1 in
        title) printf '\n%s%s%s\n' "$bold" "$2" "$plain" ;;
        part) printf '\n  %s%s%s  %s\n' "$bold" "$2" "$plain" "$3" ;;
        good) fact "$2" "$good$3$plain" ;;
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
        hint) printf '\n  %s%s%s\n' "$dim" "$2" "$plain" ;;
    esac
}
title() { emit title "$1"; }
row() { [ -z "${2// /}" ] || emit row "$1" "$2"; }
summary() { [ -z "${RESCUE_FIELDS-}" ] || tell "summary-$1" "$2" "${3-}"; }
emit_all() {
    local fields
    while IFS= read -r line; do
        mapfile -t -d $'\t' fields <<<"$line"
        fields[-1]=${fields[-1]%$'\n'}
        emit "${fields[@]}"
    done
}

judge() {
    mkdir -p "$run/score"
    printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "${5-}" >"$run/score/$1.new" && mv "$run/score/$1.new" "$run/score/$1"
}
verdict() { judge "$1" "$2" "$3" "$4" "${5-}"; summary "${6:-$3}" "$4" "${5-}"; }

processor_name() { awk -F': ' '/model name/ {gsub(/\((R|TM)\)/, "", $2); gsub(/ +/, " ", $2); print $2; exit}' /proc/cpuinfo; }
megabytes_to_test() { awk '/MemAvailable/ {print int($2 / 1024 * 0.6)}' /proc/meminfo; }

heats() {
    local sensor name heat limit usual
    for sensor in "$sys"/class/hwmon/hwmon*; do
        heat=$(cat "$sensor/temp1_input" 2>/dev/null) || continue
        case $(cat "$sensor/name") in
            coretemp | k10temp | zenpower) name=Processor file=temp1_crit usual=95 ;;
            nvme) name=$(cat "$sensor/device/model" 2>/dev/null) file=temp1_max usual=70 ;;
            drivetemp) name=$(cat "$sensor/device/model" 2>/dev/null) file=temp1_max usual=60 ;;
            *) continue ;;
        esac
        limit=$(($(cat "$sensor/$file" 2>/dev/null || echo 0) / 1000))
        [ $limit -ge 45 ] && [ $limit -le 110 ] || limit=$usual
        name=$(sed 's/ *$//' <<<"${name:-Disk}")
        printf '%s\t%s\t%s\n' "$name" $((heat / 1000)) "$limit"
    done
}

is_dongle() {
    udevadm info --query=property "$1" | grep -qx ID_VENDOR_ID=303a || lsblk -nro LABEL "$1" | grep -qx RDBG-RESCUE
}
found_disks() {
    lsblk -dnpo NAME,TYPE,TRAN,SIZE | awk '
        $2 != "disk" || $NF == "0B" || $1 ~ /zram|loop|\/fd[0-9]/ {next}
        $3 == "usb" {last = last $1 "\n"; next}
        {print $1}
        END {printf "%s", last}' | while read -r disk; do
        is_dongle "$disk" || echo "$disk"
    done
}
disks() {
    local found
    found=$(found_disks)
    [ -n "$found" ] || return 0
    {
        flock 9
        touch "$run/disks-in-order"
        grep -vxFf "$run/disks-in-order" <<<"$found" >>"$run/disks-in-order"
        grep -xF "$found" "$run/disks-in-order"
    } 9>"$run/disks-in-order.lock"
}
disk_number() { disks | grep -nxF "$1" | cut -d: -f1; }
disk_of() { lsblk -nsrpo NAME,TYPE "$1" 2>/dev/null | awk '$2 == "disk" {print $1; exit}'; }
value_of() { lsblk -bdno "$2" "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'; }
size_words() { sed -E 's/^ *([0-9.]+)([KMGT])$/\1 \2B/' <<<"$1"; }
human_size() { size_words "$(lsblk -dno SIZE "$1")"; }
disk_name() { echo "$(lsblk -dno MODEL "$1" | sed 's/ *$//'), $(human_size "$1")"; }
volume_name() {
    local name
    name=$(value_of "$1" LABEL | tr -d '[:cntrl:]')
    echo "${name:-${1##*/}}"
}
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
            label=$(printf '%b' "$label" | tr -d '[:cntrl:]')
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$device" "$number" "$(size_words "$size")" "${system:--}" "${label:--}" "$state"
        done
    done
}

show_volume_groups() {
    lsblk -nro FSTYPE | grep -qx LVM2_member || return 0
    vgs --noheadings -o vg_name 2>/dev/null | while read -r group; do
        vgchange -qq -ay --config "activation { read_only_volume_list = [ \"$group\" ] }" "$group" >/dev/null 2>&1
    done
    udevadm settle -t 5
}

used_part() {
    local place
    place=$(timeout -k 2 15 bash -c '. "$0"; volume_places=$1 open_volume "$2"' "${BASH_SOURCE[0]}" "$run/used" "$1") || return
    [ -n "$place" ] || return
    df --output=pcent "$place" 2>/dev/null | tr -dc 0-9
    umount "$place" 2>/dev/null
}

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
    systemd-run --scope --quiet --collect mount "$@" "$device" "$place" 2>/run/rescue/mount-error
    status=$?
    losetup --detach "$device"
    [ "$status" = 0 ] && echo "$place"
}
close_volume() { [ -e "/run/rescue/${1##*/}.kept" ] || umount "/run/rescue/${1##*/}" 2>/dev/null; }

root_in() {
    for part in "" root @ @rootfs; do
        [ -f "$1/$part/$2" ] && [ -d "$1/$part/etc" ] && echo "$part" && return
    done
    return 1
}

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
