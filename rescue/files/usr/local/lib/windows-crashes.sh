# Why Windows crashed, for "rescue crashes". Reads the System event log and the
# first page of the crash files, and explains the usual causes.

known=/usr/local/share/rescue

# One line for each event that matters: seconds, source, number, stop code.
log_events() {
    evtxexport -f xml "$1" 2>/dev/null | awk '
        function value(line) {sub(/^[^>]*>/, "", line); sub(/<.*/, "", line); return line}
        function seconds(time) {gsub(/[-T:]/, " ", time); return mktime(substr(time, 1, 19))}
        /<Provider / {split($0, part, "\""); source = part[2]; number = time = code = ""; strings = 0}
        /<EventID/ {number = value($0)}
        /<TimeCreated / {split($0, part, "\""); time = seconds(part[2])}
        /<Data/ {
            strings++
            if (source == "Microsoft-Windows-Kernel-Power" && /"BugcheckCode"/) code = value($0)
            if (number == 1001 && strings == 1) code = value($0)
        }
        /<\/Event>/ {
            if (source == "Disk") source = "disk"
            print time "\t" source "\t" number "\t" code
        }'
}

number_at() { od -An -v -t "u$3" -j "$2" -N "$3" "$1" 2>/dev/null | tr -d " "; }

# The same line for a crash file. Only its header is read.
dump_event() {
    case $(head -c 8 "$1" 2>/dev/null) in
        PAGEDU64) code=$(number_at "$1" 56 4) time=$(number_at "$1" 4008 8) ;;
        PAGEDUMP) code=$(number_at "$1" 40 4) time=$(number_at "$1" 4032 8) ;;
        *) return ;;
    esac
    # Windows counts tenths of microseconds since 1601.
    printf '%s\tdump\t0\t%s\n' "$((time / 10000000 - 11644473600))" "$code"
}

# From all events to one line for each cause: kind, how often, the last time,
# the first and the second key to look it up with.
group_events() {
    sort -n | awk -F'\t' -v known="$known/windows-events" '
        function hex(text,   sum, i) {
            if (text !~ /^0[xX]/) return text + 0
            text = tolower(substr(text, 3)); sub(/[^0-9a-f].*/, "", text)
            for (i = 1; i <= length(text); i++) sum = sum * 16 + index("0123456789abcdef", substr(text, i, 1)) - 1
            return sum
        }
        function count(kind, first, second, time,   key) {
            key = kind "\t" first "\t" second; times[key]++; last[key] = time
        }
        function crash(code, time) {count("crash", sprintf("%X", code), "-", time); crashed[code] = time; stopped = time}
        BEGIN {while ((getline row < known) > 0) {split(row, part, "\t"); wanted[part[1], part[2]] = 1}}
        {event[NR] = $0}
        END {
            # First what Windows wrote after a crash, then what only the others know.
            for (i = 1; i <= NR; i++) {
                split(event[i], at, "\t")
                if (at[3] == 1001 && at[2] ~ /BugCheck|SystemErrorReporting/) {crash(hex(at[4]), at[1]); reported[++reports] = at[1]}
                if ((at[2], at[3]) in wanted) count("error", at[2], at[3], at[1])
            }
            for (i = 1; i <= NR; i++) {
                split(event[i], at, "\t")
                if (at[2] == "Microsoft-Windows-Kernel-Power" && at[3] == 41) {
                    near = 0
                    for (j = 1; j <= reports; j++) near += (at[1] - reported[j]) ^ 2 < 600 ^ 2
                    if (at[4] + 0 == 0) count("power", "-", "-", at[1])
                    else if (!near) crash(at[4] + 0, at[1])
                }
                if (at[2] == "dump" && (at[1] - crashed[at[4] + 0]) ^ 2 > 86400 ^ 2) crash(at[4] + 0, at[1])
            }
            for (key in times) {split(key, part, "\t"); print part[1] "\t" times[key] "\t" last[key] "\t" part[2] "\t" part[3]}
        }' | sort -t "$(printf '\t')" -k3,3nr
}

how_often() { [ "$1" = 1 ] && echo "once" || echo "$1 times"; }
when() { [ "$1" = 1 ] && echo "once, on $(day "$2")" || echo "$1 times, last on $(day "$2")"; }
day() { date -u -d "@$1" '+%-d %b %Y, %H:%M'; }

tell_crash() {
    IFS=$'\t' read -r _ name words < <(grep "^$3"$'\t' "$known/stop-codes")
    emit part "Stop code 0x$3" "${name:-not a common one}"
    fail Crashed "$(when "$1" "$2")"
    row Meaning "${words:-Search the web for \"stop code 0x$3\".}"
}

tell_events() {
    while IFS=$'\t' read -r _ often last code _; do tell_crash "$often" "$last" "$code"; done < <(grep ^crash <<<"$1")
    while IFS=$'\t' read -r _ often last _; do
        emit part "Switched off without warning" ""
        care Happened "$(when "$often" "$last")"
        row Meaning "The PC lost its power, or it hung and was switched off by hand."
    done < <(grep ^power <<<"$1")
    while IFS=$'\t' read -r _ often last source number; do
        IFS=$'\t' read -r _ _ kind words < <(grep "^$source"$'\t'"$number"$'\t' "$known/windows-events")
        case $source in *WHEA*) what=Hardware ;; *) what=Disk ;; esac
        emit part "$what" "${source#Microsoft-Windows-}, event $number"
        emit "$kind" Reported "$(when "$often" "$last")"
        row Meaning "$words"
    done < <(grep ^error <<<"$1")
}

show_windows() {
    events=$({
        log_events "$1/Windows/System32/winevt/Logs/System.evtx"
        for file in "$1"/Windows/Minidump/*.dmp "$1/Windows/MEMORY.DMP"; do [ -f "$file" ] && dump_event "$file"; done
    } | group_events)
    crashes=$(awk '/^crash/ {sum += $2} END {print sum + 0}' <<<"$events")
    if [ -z "$events" ]; then
        okay Result "Windows wrote down no crashes and no errors"
        summary good "No crashes found"
    else
        tell_events "$events"
        emit hint "The times are in UTC."
        summary "$([ "$crashes" = 0 ] && echo row || echo fail)" "$([ "$crashes" = 0 ] && echo "No crashes, but other problems" || echo "Crashed $(how_often "$crashes")")"
    fi
}

show_crashes() {
    title "Why Windows crashed"
    windows=0 locked=0
    while IFS=$'\t' read -r device number size system label state; do
        [ "$system" = BitLocker ] && locked=$((locked + 1))
        [ "$system" = ntfs ] || continue
        place=$(open_volume "$device") || continue
        if [ -d "$place/Windows/System32" ]; then
            windows=$((windows + 1))
            row Windows "on disk $number, ${device##*/}, $size"
            show_windows "$place"
        fi
        close_volume "$device"
    done < <(volumes)
    [ "$windows" = 0 ] || return
    if [ "$locked" -gt 0 ]; then
        row Windows "is locked with BitLocker, so its log cannot be read here"
        summary row "Windows is locked"
    else
        row Windows "was not found on this PC"
        summary row "No Windows found"
    fi
}
