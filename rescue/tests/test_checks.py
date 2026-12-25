#!/usr/bin/env python3
"""Runs the checks of the rescue system for invented PCs: with files instead of
/sys and small programs instead of smartctl, lsblk and the others.

    rescue/tests/test_checks.py
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
LOCAL = HERE.parent / "rootfs/usr/local"
GB = 10**9

FAKES = {
    # Columns of disks: name, bus, 1 if it turns, model, size, sample.
    "lsblk": r'''
disk=$(basename "${!#}")
row() { awk -F'|' -v name="$disk" '$1 == name' "$PC/disks"; }
case "$*" in
    "-dnpo NAME,TYPE,TRAN,SIZE") awk -F'|' 'NF {print "/dev/" $1, "disk", $2, $5}' "$PC/disks" ;;
    "-dno MODEL "*) row | cut -d'|' -f4 ;;
    "-dno SIZE "*) row | cut -d'|' -f5 ;;
    "-dno TRAN "*) row | cut -d'|' -f2 ;;
    "-dno TRAN,ROTA "*) row | awk -F'|' '{print $2, $3}' ;;
    "-bdno SIZE "*) cat "$PC/bytes" ;;
    "-bnrpo "*) cat "$PC/partitions" ;;
    "-nrpo NAME,TYPE,SIZE,FSTYPE,LABEL "*) cat "$PC/volumes" 2>/dev/null ;;
esac''',
    "smartctl": '''name=$(basename "${!#}"); cat "$SMART/$(awk -F'|' -v name="$name" '$1 == name {print $6}' "$PC/disks")"''',
    "udevadm": "", "modprobe": "", "rescue-job": "echo started", "sleep": "", "ping": "", 
    # Nothing is mounted, and nothing goes to the real internet.
    "timeout": 'case $1 in -k) exit 1 ;; 4) [ -e "$PC/internet" ]; exit ;; esac; shift; "$@"',
    "hdparm": '''echo " Timing: 100 MB in 3 seconds = $(cat "$PC/speed-$(basename "$3")") MB/sec"''',
    "efibootmgr": 'cat "$PC/efibootmgr"', "dmesg": 'cat "$PC/dmesg" 2>/dev/null',
    "ip": 'case $1 in route) cat "$PC/route" 2>/dev/null ;; *) echo "2: eno1 inet $(cat "$PC/address" 2>/dev/null) brd" ;; esac', "getent": '[ -e "$PC/names" ]',
    "dmidecode": 'cat "$PC/dmi-$2" 2>/dev/null', "lspci": 'cat "$PC/lspci" 2>/dev/null',
    "memtester": 'cat "$PC/memtester"; exit "$(cat "$PC/memtester-code")"',
}


class Pc:
    def __init__(self, disks=("nvme0n1|nvme|0|Samsung SSD 980 500GB|465.8G|nvme-good",), **files):
        self.root = pathlib.Path(tempfile.mkdtemp(prefix="pc-"))
        self.sys = self.root / "sys"
        self.write("disks", "\n".join(disks))
        self.write("sys/class/dmi/id/sys_vendor", "LENOVO")
        self.write("sys/class/dmi/id/product_name", "ThinkPad T14 Gen 2")
        for name, text in files.items():
            self.write(name.replace("__", "-"), text)

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(str(text) + "\n")

    def heat(self, name, degrees, limit=100, number=0, file="crit"):
        self.write(f"sys/class/hwmon/hwmon{number}/name", name)
        self.write(f"sys/class/hwmon/hwmon{number}/temp1_input", degrees * 1000)
        self.write(f"sys/class/hwmon/hwmon{number}/temp1_{file}", limit * 1000)
        return self

    def battery(self, held):
        for name, text in dict(capacity=83, status="Discharging", energy_full=held * 500000, energy_full_design=50000000,
                               cycle_count=412, manufacturer="SANYO", model_name="5B10W", technology="Li-poly").items():
            self.write(f"sys/class/power_supply/BAT0/{name}", text)
        return self

    def run(self, *words, fields=True):
        environment = dict(os.environ, PATH=f"{FAKE}:/usr/sbin:/usr/bin:/sbin:/bin", PC=str(self.root), SMART=str(FAKE.parent / "smart"),
                           RESCUE_LIB=str(LOCAL / "lib"), RESCUE_SHARED=str(LOCAL / "share/rescue"), LC_ALL="C.UTF-8",
                           RESCUE_SYS=str(self.sys), RESCUE_STATE=str(self.root / "state"))
        result = subprocess.run(["bash", LOCAL / "sbin/rescue", *(["fields"] if fields else []), *words], env=environment,
                                capture_output=True, text=True, timeout=60)
        assert result.stderr == "", result.stderr
        return [line.split("\t") for line in result.stdout.splitlines()] if fields else result.stdout

    def score(self, *checks):
        for check in checks:
            self.run(check)
        lines = self.run("score")
        return next(line for line in lines if line[0] == "score"), {line[1]: line[2:] for line in lines if line[0] == "segment"}


def of(lines, kind):
    return [line[1:] for line in lines if line[0] == kind]


def disk(sample, name="sda", bus="sata", turns=1):
    return f"{name}|{bus}|{turns}|Example|931.5G|{sample}"


class Score(unittest.TestCase):
    def expect(self, pc, checks, number, state, text):
        score, segments = pc.score(*checks)
        self.assertEqual(score[1:4], [number, state, text])
        if number:
            self.assertEqual(int(number), max(0, 100 - sum(int(segment[4]) for segment in segments.values())))
        return score, segments

    def test_nothing_checked(self):
        score, segments = self.expect(Pc(), [], "", "unknown", "Nothing was checked yet")
        self.assertEqual({segment[1] for segment in segments.values()}, {"unknown"})

    def test_good_laptop(self):
        pc = Pc().heat("coretemp", 52).battery(92)
        score, segments = self.expect(pc, ["pc", "health", "messages"], "100", "good", "No problems found")
        self.assertEqual(score[5], "4 of 8 areas checked. Unknown: memory, disk speed, network, start")
        self.assertEqual(segments["Memory"][1:3], ["unknown", "Not checked yet"])

    def test_desktop_has_no_battery(self):
        score, segments = self.expect(Pc().heat("k10temp", 40), ["pc"], "100", "unknown", "No problems found")
        self.assertNotIn("Battery", segments)
        self.assertIn("1 of 7 areas", score[5])

    def test_failing_disk_leaves_at_most_20(self):
        pc = Pc([disk("ssd-good"), disk("hdd-failing", "sdb")]).heat("coretemp", 91).battery(71)
        score, segments = self.expect(pc, ["pc", "health"], "0", "fail", "Disk 2 is failing")
        self.assertEqual([segments[name][4] for name in ("Disks", "Heat", "Battery")], ["80", "15", "5"])
        self.assertEqual(self.expect(Pc([disk("hdd-failing")]), ["health"], "20", "fail", "Disk 1 is failing")[0][4],
                         "Copy its data before anything else.")

    def test_faulty_memory(self):
        pc = Pc(memtester="  Stuck Address : ok\n  Random Value : FAILURE: 0x1 != 0x2 at offset 0x3", memtester__code=1)
        self.expect(pc, ["health", "memory"], "20", "fail", "The memory is faulty")

    def test_worst_disk_counts_and_not_the_sum(self):
        self.expect(Pc([disk("hdd-bad-places"), disk("nvme-worn", "nvme0n1", "nvme", 0)]), ["health"], "75", "care", "Disk 1 has 24 bad places")

    def test_other_disks(self):
        for sample, number, state, text in (
            ("nvme-over", "80", "care", "Disk 1 is worn out by 131%"), ("nvme-errors", "50", "fail", "Disk 1 has lost data in 17 places"),
            ("nvme-spare", "20", "fail", "Disk 1 is failing"), ("hdd-pending", "50", "fail", "Disk 1 has lost data in 8 places"),
            ("hdd-cable", "95", "good", "Disk 1 had errors on its cable"), ("nvme-hot", "100", "good", "No problems found"),
        ):
            with self.subTest(sample):
                self.expect(Pc([disk(sample)]), ["health"], number, state, text)

    def test_disk_without_smart_makes_the_whole_unknown(self):
        score, segments = self.expect(Pc([disk("usb-silent", "sdb", "usb", 0)]), ["health", "messages"], "100", "unknown", "No problems found")
        self.assertEqual(segments["Disks"][1], "unknown")
        self.assertEqual(score[4], "But the disks do not tell how they are.")

    def test_no_disk(self):
        pc = Pc([])
        self.expect(pc, ["health"], "40", "fail", "No disk found")
        for check, words in dict(health="none found", disks="none found", speed="none that can be measured").items():
            self.assertIn(["row", "Disks", words], pc.run(check))

    def test_a_new_result_replaces_the_old_one(self):
        pc = Pc([disk("hdd-failing")])
        self.expect(pc, ["health"], "20", "fail", "Disk 1 is failing")
        pc.write("disks", disk("hdd-good"))
        self.expect(pc, ["health"], "100", "good", "No problems found")

    def test_text(self):
        pc = Pc([disk("hdd-failing")])
        pc.run("health")
        text = pc.run("score", fields=False)
        self.assertIn("20 of 100  Disk 1 is failing. Copy its data", text)
        self.assertIn("-80  Disk 1 is failing", text)


class Health(unittest.TestCase):
    def meters(self, sample):
        lines = Pc([disk(sample)]).run("health")
        return of(lines, "condition")[0], {meter[0]: meter[1:] for meter in of(lines, "meter")}

    def test_nvme(self):
        condition, meters = self.meters("nvme-worn")
        self.assertEqual(condition[:3], ["3", "care", "Worn"])
        self.assertEqual(meters["Wear"][:3], ["97% used", "97", "care"])
        self.assertEqual(meters["Written"][0], "640 TB")

    def test_heat_alone_is_not_a_failing_disk(self):
        condition, meters = self.meters("nvme-hot")
        self.assertEqual(condition[1], "good")
        self.assertEqual(meters["Heat"][2], "fail")

    def test_hard_disk_has_no_invented_percent(self):
        condition, meters = self.meters("hdd-old")
        self.assertEqual(condition[:2], ["", "good"])
        self.assertEqual(meters["Running for"][0], "8.1 years")
        self.assertNotIn("Wear", meters)

    def test_lost_places_are_not_counted_twice(self):
        self.assertEqual(self.meters("hdd-failing")[1]["Unreadable"][0], "312 places")

    def test_raw_values_come_after_more(self):
        lines = Pc([disk("ssd-good")]).run("health")
        kinds = [line[0] for line in lines]
        self.assertLess(kinds.index("more"), kinds.index("raw"))
        self.assertGreater(kinds.index("more"), kinds.index("meter"))

    def test_without_smart(self):
        condition, meters = self.meters("usb-silent")
        self.assertEqual(condition[1], "unknown")
        self.assertEqual(meters, {})


class Others(unittest.TestCase):
    def test_pc_without_sensors_and_battery(self):
        lines = Pc().run("pc")
        self.assertIn(["Heat", "This PC has no sensors that can be read here."], of(lines, "row"))
        self.assertEqual(of(lines, "meter"), [])

    def test_hot_processor_and_worn_battery(self):
        lines = Pc().heat("coretemp", 101).battery(38).run("pc")
        meters = {meter[0]: meter[1:4] for meter in of(lines, "meter")}
        self.assertEqual(meters["Processor"], ["101 °C", "101", "fail"])
        self.assertEqual(meters["Battery"], ["holds 38% of when it was new", "38", "fail"])

    def test_map_of_a_disk(self):
        mib = 2**20
        pc = Pc([disk("hdd-failing")], bytes=1000 * GB, partitions="\n".join((
            f"/dev/sda disk 0 {1000 * GB}   ",
            f"/dev/sda2 part 206848 {600 * GB} ntfs Windows Microsoft\\x20basic\\x20data",
            f"/dev/sda1 part 2048 {100 * mib} vfat SYSTEM EFI\\x20System",
            f"/dev/sda3 part {(600 * GB + 101 * mib) // 512 + 1} {200 * GB} BitLocker  Microsoft\\x20basic\\x20data",
            f"/dev/mapper/x crypt  {200 * GB} ext4  ",
        )))
        pieces = of(pc.run("disks"), "piece")
        self.assertEqual([piece[0] for piece in pieces], ["sda1", "sda2", "sda3", ""])
        self.assertEqual([piece[2] for piece in pieces], ["boot", "windows", "locked", "free"])
        self.assertEqual(pieces[1][5], "Windows")
        self.assertEqual(pieces[0][3], "FAT, 100 MB, starts the PC")
        # A failing disk is not read for the filling of its volumes.
        self.assertEqual(pieces[1][4], "")

    def test_network_stops_at_the_broken_link(self):
        pc = Pc()
        hops = of(pc.run("network"), "hop")
        self.assertEqual(hops[0][1], "fail")
        pc.write("sys/class/net/eno1/carrier", 1)
        pc.write("sys/class/net/eno1/device/x", "")
        pc.write("sys/class/net/eno1/speed", 1000)
        hops = of(pc.run("network"), "hop")
        self.assertEqual([hop[:2] for hop in hops], [["Cable", "good"], ["Address", "fail"], ["Router", "unknown"], ["Internet", "unknown"], ["Names", "unknown"]])
        self.assertEqual(pc.score()[0][1], "95")
        pc.write("route", "default via 192.168.178.1 dev eno1")
        pc.write("address", "192.168.178.52/24")
        pc.write("internet", "")
        hops = of(pc.run("network"), "hop")
        self.assertEqual([hop[1] for hop in hops], ["good", "good", "good", "good", "fail"])
        pc.write("names", "")
        pc.run("network")
        self.assertEqual(pc.score()[0][1], "100")

    def test_speed_is_compared(self):
        pc = Pc([disk("hdd-good"), disk("nvme-good", "nvme0n1", "nvme", 0)], **{"speed__sda": 11, "speed__nvme0n1": 2140})
        lines = pc.run("speed")
        self.assertEqual([meter[1:4] for meter in of(lines, "meter")], [["11 MB/s", "0", "care"], ["2140 MB/s", "61", "good"]])
        self.assertEqual(len(of(lines, "scale")), 3)

    def test_start_entries(self):
        pc = Pc(efibootmgr="BootCurrent: 0003\nTimeout: 0 seconds\nBootOrder: 0003,0002,0000,0001\nBoot0000* Windows Boot Manager\tHD(1)\n"
                           "Boot0001* debian\tHD(1)\nBoot0002  Old Linux\tHD(1)\nBoot0003* USB HDD: rdbg\tUSB")
        pc.write("sys/firmware/efi/x", "")
        lines = pc.run("starts")
        self.assertEqual([entry[1:3] for entry in of(lines, "entry")], [["USB HDD: rdbg", ""], ["Old Linux", "unknown"], ["Windows Boot Manager", "good"], ["debian", ""]])
        self.assertEqual(of(lines, "summary-row")[0][0], "First: Windows Boot Manager")

    def test_messages_are_grouped(self):
        pc = Pc(dmesg="[ 1.2] ACPI BIOS Error (bug): x\n[ 41.7] ata1.00: failed command: READ DMA EXT\n[ 41.8] I/O error, dev sda, sector 12")
        lines = pc.run("messages")
        self.assertEqual([group[:3] for group in of(lines, "group")], [["Disk", "2", "care"], ["BIOS", "1", "row"]])
        self.assertEqual(len(of(lines, "raw")), 3)
        self.assertEqual(pc.score()[0][1], "90")

    def test_memory_tells_its_progress(self):
        pc = Pc(memtester="".join(f"  Test {number} : ok\n" for number in range(18)), memtester__code=0)
        lines = pc.run("memory")
        self.assertEqual(of(lines, "meter")[0][:3], ["Result", "no errors", "100"])

    def test_hardware(self):
        pc = Pc(**{"dmi__17": "Memory Device\n\tSize: 8 GB\n\tLocator: DIMM0\n\tType: DDR4\n\tSpeed: 3200 MT/s\n\tManufacturer: Samsung\n\tPart Number: M471\n"
                              "\tConfigured Memory Speed: 2667 MT/s\n\nMemory Device\n\tSize: No Module Installed\n\tLocator: DIMM1\n\tType: Unknown\n",
                   "lspci": '00:02.0 "VGA compatible controller" "Intel Corporation" "TigerLake GT2" -r01 "" ""\n'
                            '00:1f.6 "Ethernet controller" "Intel Corporation" "I219-V" "" ""'}).battery(71)
        lines = pc.run("hardware")
        rows = {row[0]: row[1] for row in of(lines, "row")}
        self.assertEqual(rows["DIMM0"], "8 GB DDR4, 2667 MT/s of 3200 MT/s, Samsung M471")
        self.assertEqual(rows["DIMM1"], "empty")
        self.assertEqual(rows["Card"], "Intel TigerLake GT2")
        self.assertEqual(rows["Cycles"], "412 times charged and used")
        self.assertEqual([part[0] for part in of(lines, "part")], ["Processor", "Memory", "Mainboard", "Battery", "Graphics", "Network", "USB devices"])

    def test_every_module_has_its_function_and_every_check_text(self):
        script = (LOCAL / "sbin/rescue").read_text()
        for line in (LOCAL / "share/rescue/modules").read_text().splitlines():
            if line.startswith("#"):
                continue
            fields = line.split("\t")
            self.assertEqual(len(fields), 10, line)
            if fields[1] in ("check", "page", "score"):
                self.assertIn(f"check_{fields[0]}()", script)


class Crashes(unittest.TestCase):
    def test_line_of_time(self):
        day = 86400
        start = 1796000000
        events = [(start, "Microsoft-Windows-Kernel-Power", 41, "0"), (start + day, "disk", 7, ""), (start + 2 * day, "disk", 7, ""),
                  (start + 3 * day, "Microsoft-Windows-WER-SystemErrorReporting", 1001, "0x0000007a (0x1, 0x2)"), (start + 4 * day, "disk", 7, "")]
        text = "\n".join("\t".join(map(str, event)) for event in events)
        command = f'. "{LOCAL}/lib/rescue.sh"; . "{LOCAL}/lib/windows-crashes.sh"; tell_events "$(group_events)"'
        result = subprocess.run(["bash", "-c", command], input=text, capture_output=True, text=True,
                                env=dict(os.environ, RESCUE_FIELDS="1", RESCUE_SHARED=str(LOCAL / "share/rescue"), PATH=f"{FAKE}:/usr/bin:/bin"))
        self.assertEqual(result.stderr, "")
        lines = [line.split("\t") for line in result.stdout.splitlines()]
        self.assertEqual([line[3] for line in lines], ["Problem with a disk (disk 7)", "Crash 0x7A KERNEL_DATA_INPAGE_ERROR",
                                                       "Problem with a disk (disk 7)", "Switched off without warning"])
        self.assertTrue(lines[2][4].startswith("2 times since"))
        self.assertTrue(lines[0][5])
        self.assertEqual(lines[2][5], "")


if __name__ == "__main__":
    folder = pathlib.Path(tempfile.mkdtemp(prefix="rescue-tests-"))
    tempfile.tempdir = str(folder)
    FAKE = folder / "bin"
    FAKE.mkdir()
    for name, script in FAKES.items():
        (FAKE / name).write_text(f"#!/bin/bash\n{script}\n")
        (FAKE / name).chmod(0o755)
    # The awk of Debian, not a larger one of this computer.
    if shutil.which("mawk"):
        (FAKE / "awk").symlink_to(shutil.which("mawk"))
    subprocess.run([sys.executable, HERE / "samples.py", folder], check=True)
    try:
        unittest.main()
    finally:
        shutil.rmtree(folder)
