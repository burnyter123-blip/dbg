"""Writes what smartctl says about invented disks, as "smartctl --json=g -iHA"
does, into DIRECTORY/smart/NAME. The form is that of smartctl 7.4."""
import pathlib
import sys

GB = 10**9
ATTRIBUTES = {5: "Reallocated_Sector_Ct", 9: "Power_On_Hours", 177: "Wear_Leveling_Count", 187: "Reported_Uncorrect",
              194: "Temperature_Celsius", 197: "Current_Pending_Sector", 198: "Offline_Uncorrectable",
              199: "UDMA_CRC_Error_Count", 241: "Total_LBAs_Written"}


def flat(key, value):
    if isinstance(value, dict):
        yield f"{key} = {{}};"
        for name, inner in value.items():
            yield from flat(f"{key}.{name}", inner)
    elif isinstance(value, list):
        yield f"{key} = [];"
        for number, inner in enumerate(value):
            yield from flat(f"{key}[{number}]", inner)
    else:
        text = f'"{value}"' if isinstance(value, str) else str(value).lower()
        yield f"{key} = {text};"


def ata(model, size, turns, hours, heat, passed=True, rated=None, **raw):
    values = {5: 0, 9: hours, 194: heat, 197: 0, 198: 0, 199: 0} | {int(name[1:]): value for name, value in raw.items()}
    table = [{"id": number, "name": ATTRIBUTES[number], "value": (rated or {}).get(number, 100), "worst": 100, "thresh": 10,
              "when_failed": "", "raw": {"value": value, "string": str(value)}} for number, value in sorted(values.items())]
    return {"smartctl": {"version": [7, 4]}, "device": {"protocol": "ATA"}, "model_name": model, "serial_number": "S1",
            "user_capacity": {"blocks": size // 512, "bytes": size}, "rotation_rate": turns,
            "smart_status": {"passed": passed}, "ata_smart_attributes": {"revision": 1, "table": table},
            "power_on_time": {"hours": hours}, "power_cycle_count": 900, "temperature": {"current": heat}}


def nvme(model, size, passed=True, **values):
    log = dict(critical_warning=0, temperature=38, available_spare=100, available_spare_threshold=10, percentage_used=4,
               data_units_read=91234567, data_units_written=82031250, power_cycles=812, power_on_hours=6203,
               unsafe_shutdowns=31, media_errors=0, num_err_log_entries=2, warning_temp_time=0, critical_comp_time=0) | values
    return {"smartctl": {"version": [7, 4]}, "device": {"protocol": "NVMe"}, "model_name": model, "serial_number": "S2",
            "nvme_total_capacity": size, "user_capacity": {"blocks": size // 512, "bytes": size},
            "smart_status": {"passed": passed}, "nvme_smart_health_information_log": log,
            "temperature": {"current": log["temperature"]}, "power_on_time": {"hours": log["power_on_hours"]}}


DISKS = {
    "nvme-good": nvme("Samsung SSD 980 500GB", 500 * GB),
    "nvme-worn": nvme("KINGSTON SNV2S1000G", 1000 * GB, percentage_used=97, available_spare=62, data_units_written=1250000000, power_on_hours=30211),
    "nvme-over": nvme("KINGSTON SNV2S1000G", 1000 * GB, percentage_used=131),
    "nvme-hot": nvme("WD_BLACK SN770 1TB", 1000 * GB, passed=False, critical_warning=2, temperature=84),
    "nvme-spare": nvme("INTEL SSDPEKNW512G8", 512 * GB, passed=False, critical_warning=1, available_spare=4),
    "nvme-errors": nvme("CT1000P3SSD8", 1000 * GB, media_errors=17),
    "hdd-good": ata("WDC WD10EZEX-08WN4A0", 1000 * GB, 7200, 9120, 34),
    "hdd-old": ata("ST2000DM001-1ER164", 2000 * GB, 7200, 71000, 41),
    "hdd-failing": ata("ST1000LM035-1RK172", 1000 * GB, 5400, 21877, 39, passed=False, r5=1864, r197=312, r198=312),
    "hdd-pending": ata("ST1000LM035-1RK172", 1000 * GB, 5400, 21877, 39, r197=8),
    "hdd-bad-places": ata("TOSHIBA MQ01ABD100", 1000 * GB, 5400, 15000, 36, r5=24),
    "hdd-hot": ata("TOSHIBA MQ01ABD100", 1000 * GB, 5400, 15000, 63),
    "hdd-cable": ata("WDC WD10EZEX-08WN4A0", 1000 * GB, 7200, 9120, 34, r199=212),
    "ssd-good": ata("Samsung SSD 860 EVO 250GB", 250 * GB, 0, 9120, 31, rated={177: 93}, r177=120, r241=41 * 10**12 // 512),
    "ssd-worn": ata("Samsung SSD 860 EVO 250GB", 250 * GB, 0, 39120, 31, rated={177: 4}, r177=1980, r241=410 * 10**12 // 512),
    "usb-silent": {"smartctl": {"version": [7, 4], "exit_status": 1}, "device": {"name": "/dev/sdb"}},
}

directory = pathlib.Path(sys.argv[1]) / "smart"
directory.mkdir(parents=True, exist_ok=True)
for name, disk in DISKS.items():
    (directory / name).write_text("json = {};\n" + "\n".join(line for key, value in disk.items() for line in flat(f"json.{key}", value)) + "\n")
