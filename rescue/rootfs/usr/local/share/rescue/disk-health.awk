# How a disk is, from "smartctl --json=g -iHA". Writes lines of emit, and at the
# end "verdict COST STATE TEXT ADVICE" for the score; see score.sh for the costs.
#
# Where the limits come from:
# - Bad, waiting and lost places are the values that a study of 100 000 disks
#   found to say most about a failure soon: Pinheiro, Weber, Barroso, "Failure
#   Trends in a Large Disk Drive Population", FAST 2007.
# - Hard disks: Backblaze estimates that half of them live longer than 6 years
#   and 9 months, "How Long Do Disk Drives Last?". An estimate, so the text says
#   "about". There is no such number for SSDs.
# - Percentage Used and Available Spare: NVM Express Base Specification, SMART /
#   Health Information. 100 % used means that the promised writes are over, not
#   that the disk fails.
# - Heat: most data sheets allow 60 C for hard disks and 70 C for SSDs. If the
#   disk tells its own limit, that one counts.

function show(kind, a, b, c, d, e) {print kind "\t" a "\t" b "\t" c "\t" d "\t" e}
function judge(points, state, text, advice) {
    if (points > cost) {cost = points; worst = state; finding = text; todo = advice}
}
# 1234567 -> 1,234,567
function digits(number,   text, end) {
    text = sprintf("%.0f", number)
    for (end = length(text) - 3; end > 0; end -= 3) text = substr(text, 1, end) "," substr(text, end + 1)
    return text
}
function bytes(number,   unit) {
    # As the makers count: 1 TB is 1000 GB.
    for (unit = 0; number >= 1000 && unit < 5; unit++) number /= 1000
    return sprintf(number < 10 && unit > 2 ? "%.1f %s" : "%.0f %s", number, substr("B KBMBGBTBPB", unit * 2 + 1, 2))
}
# The age in hours, unless the value beside it says the same.
function switched_on(hours) {return hours < 48 ? "" : digits(hours) " hours switched on. "}
function years(hours) {return hours < 48 ? digits(hours) (hours == 1 ? " hour" : " hours") : hours < 8760 ? digits(hours / 24) " days" : sprintf("%.1f years", hours / 8766)}
function places(count) {return count == 1 ? "1 place" : digits(count) " places"}

{
    at = index($0, " = ")
    if (!at) next
    key = substr($0, 6, at - 6); value = substr($0, at + 3)
    sub(/;$/, "", value); gsub(/^"|"$/, "", value)
    if (value ~ /^[0-9.]+$/ && key !~ /string$/) value += 0
    if (key ~ /^ata_smart_attributes\.table\[/) {
        split(key, part, /[][]/); row = part[2] + 0; field = substr(part[3], 2)
        if (field == "id") {id[row] = value; rows = row + 1} else attribute[row, field] = value
    } else if (key ~ /^nvme_smart_health_information_log\./) {
        sub(/^[^.]*\./, "", key); nvme[key] = value; if (key !~ /\[/) order[++keys] = key
    } else json[key] = value
}

END {
    for (row = 0; row < rows; row++) {number = id[row]; has[number] = 1; raw[number] = attribute[row, "raw.value"]; left[number] = attribute[row, "value"]}
    flash = keys > 0 || json["rotation_rate"] == "0"
    hours = keys ? nvme["power_on_hours"] : json["power_on_time.hours"]
    passed = json["smart_status.passed"]
    if (passed == "" && !keys && !rows) {
        show("condition", "", "unknown", "This disk does not tell its health", "Many USB cases do not pass it on. A disk that is slow or makes noises should still be copied soon.")
        print "verdict\t0\tunknown\tNot every disk tells its health\t"
        exit
    }

    # How much of the promised writes is used, in percent.
    worn = ""
    if (keys) worn = nvme["percentage_used"]
    # These count down from 100.
    else if (has[231]) worn = 100 - left[231]
    else if (has[233]) worn = 100 - left[233]
    else if (has[202] && json["model_name"] ~ /CT[0-9]|Crucial|Micron/) worn = 100 - left[202]
    else if (has[177]) worn = 100 - left[177]
    if (worn != "" && worn < 0) worn = ""

    warning = nvme["critical_warning"] + 0
    # Heat alone is also a "failed" of NVMe, and goes away.
    failing = passed == "false" && !(keys && warning == 2)
    lost = keys ? nvme["media_errors"] + 0 : raw[197] + 0 > raw[198] + 0 ? raw[197] : raw[198] + 0
    if (failing) judge(80, "fail", "is failing", "Copy its data before anything else.")
    if (lost > 0) judge(50, "fail", "has lost data in " places(lost), "Copy its data now, then replace it.")
    if (keys && nvme["available_spare"] + 0 < nvme["available_spare_threshold"] + 0)
        judge(50, "fail", "has used up its reserve", "Copy its data now, then replace it.")
    if (raw[5] + 0 > 0) judge(25, "care", "has " (raw[5] == 1 ? "1 bad place" : digits(raw[5]) " bad places"), "Copy what matters, and plan to replace it.")
    if (raw[187] + 0 > 0) judge(25, "care", "could not read data " (raw[187] == 1 ? "once" : digits(raw[187]) " times"), "Copy what matters, and plan to replace it.")
    if (worn != "" && worn >= 90) judge(20, "care", "is worn out by " worn "%", "Plan to replace it.")
    if (raw[199] + 0 > 0) judge(5, "care", "had errors on its cable", "Check the data cable, or replace it.")

    percent = failing || lost > 0 || worn == "" ? "" : worn > 100 ? 0 : 100 - worn
    if (cost) show("condition", percent, worst, failing ? "Failing" : worst == "fail" ? "Damaged" : raw[5] + raw[187] > 0 ? "Has bad places" : worn >= 90 ? "Worn" : "Healthy, but had cable errors", todo)
    else show("condition", percent, "good", "Healthy", percent == "" ? "The disk reports no problem." : percent "% of the writes it is built for are left.")

    heat = keys ? nvme["temperature"] : json["temperature.current"]
    if (heat != "" && heat > 0) {
        limit = json["temperature.op_limit_max"] + 0
        if (limit < 40 || limit > 100) limit = flash ? 70 : 60
        state = heat >= limit ? "fail" : heat >= limit - 5 ? "care" : "good"
        show("meter", "Heat", heat " °C", int(heat * 100 / limit), state, state == "good" ? "Fine. It should stay below " limit " °C." : "Too hot: it should stay below " limit " °C. Check the fan and the air around it.")
    }
    if (worn != "") show("meter", "Wear", worn "% used", worn, worn >= 90 ? "care" : "good", worn >= 100 ? "The writes the maker promised are over. It can go on, but nobody can say how long." : worn >= 90 ? "The writes the maker promised are nearly over." : "Counts what was written, against what the maker promised.")
    if (keys) {
        threshold = nvme["available_spare_threshold"] + 0; spare = nvme["available_spare"] + 0
        # Both are 0 if the disk does not count them.
        if (spare || threshold) show("meter", "Reserve", spare "% left", spare, spare < threshold ? "fail" : spare < threshold + 10 ? "care" : "good", "Spare cells that take over when others wear out. Below " threshold "% the disk gives a warning.")
    }
    written = keys ? nvme["data_units_written"] * 512000 : has[241] ? raw[241] * unit_of() : 0
    size = json["user_capacity.bytes"] + 0; if (!size) size = json["nvme_total_capacity"] + 0
    if (written > 0) {
        times = size ? written / size : 0
        show("meter", "Written", bytes(written), "", "", times >= 1.5 ? "As much as the whole disk, " digits(times) " times." : "Less than two times the whole disk.")
    }
    if (hours != "") {
        if (flash) show("meter", "Running for", years(hours), "", "", switched_on(hours) "For an SSD the written data says more than the age.")
        else show("meter", "Running for", years(hours), int(hours / 8766 / 6.75 * 100), hours / 8766 > 6.75 ? "care" : "good", switched_on(hours) "About half of all hard disks run longer than 6 to 7 years.")
    }
    if (has[5]) show("meter", "Bad places", raw[5] + 0 ? places(raw[5]) : "none", "", raw[5] + 0 ? "care" : "good", raw[5] + 0 ? "The disk replaced them with spare ones. More of them often follow." : "")
    if (lost > 0) show("meter", keys ? "Data errors" : "Unreadable", keys ? digits(lost) : places(lost), "", "fail", keys ? "The disk could not give back what was written." : "What was stored there cannot be read any more.")
    if (raw[187] + 0 > 0) show("meter", "Read errors", digits(raw[187]), "", "care", "So often the disk could not correct what it read.")
    if (raw[199] + 0 > 0) show("meter", "Cable errors", digits(raw[199]), "", "care", "Sent wrongly between disk and PC. The number never goes back, so what counts is if it grows.")

    show("more", "All values of the disk")
    for (i = 1; i <= keys; i++) {name = order[i]; gsub(/_/, " ", name); show("raw", toupper(substr(name, 1, 1)) substr(name, 2), nvme[order[i]])}
    for (row = 0; row < rows; row++) {name = attribute[row, "name"]; gsub(/_/, " ", name); show("raw", id[row] " " name, attribute[row, "raw.string"] ", rated " attribute[row, "value"] ", limit " attribute[row, "thresh"])}
    print "verdict\t" cost + 0 "\t" (cost ? worst : "good") "\t" finding "\t" todo
}

# Attribute 241 counts in the unit that its name tells.
function unit_of(   row, name) {
    for (row = 0; row < rows; row++) if (id[row] == 241) name = attribute[row, "name"]
    return name ~ /32MiB/ ? 33554432 : name ~ /GiB|GB/ ? 1073741824 : name ~ /LBA/ ? 512 : 0
}
