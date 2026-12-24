# The parts of the PC, for "rescue hardware".

# The values of one kind of dmidecode, one line for each: key, tab, value, and an
# empty line between two devices.
dmi_table() { dmidecode -t "$1" 2>/dev/null | awk -F': ' '/^\t[^\t]/ {print substr($1, 2) "\t" $2} /^$/ {print ""}'; }
dmi_value() { awk -F'\t' -v key="$1" '$1 == key {print $2; exit}'; }
known() { grep -v -x -i -E ' *|not (specified|available|provided)|unknown|none|to be filled by .*|default string|n/a|x+|0+'; }

gigahertz() { awk -v khz="$1" 'BEGIN {printf "%.1f GHz", khz / 1000000}'; }

show_processor() {
    local info=/proc/cpuinfo top
    emit part Processor "$(awk -F': ' '/model name/ {gsub(/\((R|TM)\)/, "", $2); print $2; exit}' $info)" cpu
    cores=$(awk -F': ' '/^physical id/ {chip = $2} /^core id/ {seen[chip, $2] = 1} END {for (i in seen) n++; print n + 0}' $info)
    [ "$cores" -gt 0 ] || cores=$(nproc)
    row Cores "$cores, with $(nproc) threads"
    top=$(cat "$sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq" 2>/dev/null)
    row Clock "${top:+up to $(gigahertz "$top"), }now $(awk -F': ' '/cpu MHz/ {if ($2 > most) most = $2} END {printf "%.1f GHz", most / 1000}' $info)"
    if grep -qwE 'vmx|svm' $info; then row Virtualization "on, for virtual machines"; else row Virtualization "off in the BIOS, or not there"; fi
}

show_memory() {
    emit part Memory "$(awk '/MemTotal/ {printf "%.1f GB usable", $2 / 1048576}' /proc/meminfo)" memory-stick
    dmi_table 17 | awk -F'\t' '
        function done() {
            if (place == "") return
            if (size !~ /^[0-9]/) value = "empty"
            else {
                value = size
                if (type != "" && type != "Unknown") value = value " " type
                if (now ~ /^[0-9]/) value = value ", " now; else if (speed ~ /^[0-9]/) value = value ", " speed
                if (now ~ /^[0-9]/ && speed ~ /^[0-9]/ && now + 0 < speed + 0) value = value " of " speed
                if (maker !~ /^(Unknown|Not Specified|Undefined|)$/) value = value ", " maker
                sub(/ +$/, "", model); if (model !~ /^(Unknown|Not Specified|Undefined|)$/) value = value " " model
            }
            print "row\t" place "\t" value
            place = ""
        }
        $1 == "" {done(); size = place = type = speed = now = maker = model = ""}
        $1 == "Size" {size = $2} $1 == "Locator" {place = $2} $1 == "Type" {type = $2} $1 == "Speed" {speed = $2}
        $1 == "Configured Memory Speed" {now = $2} $1 == "Manufacturer" {maker = $2} $1 == "Part Number" {model = $2}
        END {done()}' | emit_all
    table=$(dmi_table 16)
    most=$(dmi_value "Maximum Capacity" <<<"$table" | known)
    slots=$(dmi_value "Number Of Devices" <<<"$table")
    row "At most" "${most:+$most in $slots $([ "$slots" = 1 ] && echo slot || echo slots), says the BIOS}"
}

show_board() {
    emit part Mainboard "$(echo "$(dmi board_vendor)" "$(dmi board_name)" | known)" circuit-board
    row Model "$(dmi sys_vendor) $(dmi product_name)"
    row Serial "$(dmi product_serial | known)"
    [ "$(dmi board_serial | known)" = "$(dmi product_serial | known)" ] || row "Board serial" "$(dmi board_serial | known)"
    row BIOS "$(dmi bios_vendor) $(dmi bios_version), $(dmi_date)"
    start_words
    row Start "$start_mode"
    version=$(cat "$sys/class/tpm/tpm0/tpm_version_major" 2>/dev/null)
    row TPM "${version:+version $version}$([ -e "$sys/class/tpm/tpm0" ] || echo "none, or off in the BIOS")"
}

# 02/09/2022 is written by month, day and year.
dmi_date() { date -d "$(dmi bios_date)" '+%-d %b %Y' 2>/dev/null || dmi bios_date; }

show_battery() {
    local battery
    for battery in "$sys"/class/power_supply/BAT*; do
        battery_values "$battery" || continue
        emit part Battery "$(cat "$battery/manufacturer" "$battery/model_name" 2>/dev/null | known | paste -sd' ')" battery-medium
        emit meter Capacity "$held% of when it was new" "$held" "$held_state" "$capacity"
        row Charged "$charge%, $(cat "$battery/status" 2>/dev/null | tr '[:upper:]' '[:lower:]')"
        cycles=$(cat "$battery/cycle_count" 2>/dev/null)
        [ "${cycles:-0}" = 0 ] || row Cycles "$cycles times charged and used"
        row Kind "$(cat "$battery/technology" 2>/dev/null | known)"
        row Serial "$(cat "$battery/serial_number" 2>/dev/null | known)"
    done
}

# CLASS, tab, NAME of every PCI device.
pci() { lspci -mm 2>/dev/null | awk -F'"' '{name = $4 " " $6; gsub(/ (Corporation|Co\.,? Ltd\.?|Inc\.?|Semiconductor|Limited|Technologies|\[AMD\/ATI\]|\[AMD\])/, "", name); print $2 "\t" name}'; }

show_cards() {
    local cards picture card
    cards=$(pci)
    emit part Graphics "" monitor
    awk -F'\t' '$1 ~ /VGA|3D|Display/ {print "row\tCard\t" $2}' <<<"$cards" | emit_all
    # The drivers of graphics cards, which would know the screens, are not here.
    picture=$(cat "$sys/class/graphics/fb0/virtual_size" 2>/dev/null)
    row Screen "${picture:+${picture/,/ × }, as the BIOS has set it}"
    emit part Network "" network
    awk -F'\t' '$1 ~ /Ethernet|Network|Wireless/ {print "row\t" ($1 ~ /Ethernet/ ? "Cable" : "Wi-Fi") "\t" $2}' <<<"$cards" | emit_all
    for card in "$sys"/class/net/*; do
        [ -e "$card/device" ] && row "${card##*/}" "address $(cat "$card/address"), driver $(basename "$(readlink "$card/device/driver")")"
    done
}

show_devices() {
    local device name count=0 list=''
    for device in "$sys"/bus/usb/devices/*; do
        # Hubs and the sockets themselves are no devices of anybody.
        [ -e "$device/product" ] && [ "$(cat "$device/bDeviceClass")" != 09 ] || continue
        [ "$(cat "$device/idVendor")" = 303a ] && continue
        name=$(cat "$device/manufacturer" "$device/product" 2>/dev/null | paste -sd' ' |
            awk '{if ($1 == $2) $1 = ""; sub(/^ /, ""); print}')
        case $(cat "$device/speed" 2>/dev/null) in 1.5 | 12) speed="USB 1" ;; 480) speed="USB 2" ;; *) speed="USB 3" ;; esac
        count=$((count + 1)) list+="row	$speed	$name"$'\n'
    done
    emit part "USB devices" "$([ "$count" = 0 ] && echo none || echo "$count")" usb
    printf %s "$list" | emit_all
    emit more "All cards and chips"
    pci | awk -F'\t' '{print "raw\t" $1 "\t" $2}' | emit_all
}

show_hardware() {
    title Hardware
    show_processor
    show_memory
    show_board
    show_battery
    show_cards
    show_devices
    summary row "$(awk -F': ' '/model name/ {gsub(/\((R|TM)\)/, "", $2); sub(/ @.*/, "", $2); print $2; exit}' /proc/cpuinfo), $(awk '/MemTotal/ {printf "%.0f GB", $2 / 1048576}' /proc/meminfo)"
}
