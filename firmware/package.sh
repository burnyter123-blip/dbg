#!/bin/sh
set -eu

command -v idf.py > /dev/null || { echo "Run ESP-IDF's export.sh first." >&2; exit 1; }

firmware=$(cd "$(dirname "$0")" && pwd)
dist=$firmware/../dist/firmware
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

idf.py -C "$firmware" -B "$build" -D SDKCONFIG="$build/sdkconfig" build

mkdir -p "$dist"
python3 - "$build" "$dist" "$IDF_PATH/components/partition_table" "$firmware/../website/boards" <<'PYTHON'
import hashlib
import json
import pathlib
import shutil
import sys

build, dist = map(pathlib.Path, sys.argv[1:3])
sys.path.insert(0, sys.argv[3])
import gen_esp32part

project = json.loads((build / "project_description.json").read_text())
flash_files = json.loads((build / "flasher_args.json").read_text())["flash_files"]
parts = []
for offset, name in sorted((int(offset, 0), name) for offset, name in flash_files.items()):
    source = build / name
    content = source.read_bytes()
    shutil.copyfile(source, dist / source.name)
    parts.append({"file": source.name, "offset": offset, "size": len(content),
                  "sha256": hashlib.sha256(content).hexdigest()})

table = gen_esp32part.PartitionTable.from_binary((dist / "partition-table.bin").read_bytes())
board = table.find_by_name("board")
(dist / "firmware.json").write_text(json.dumps({
    "version": project["project_version"],
    "chip": project["target"],
    "parts": parts,
    "board": {"offset": board.offset, "size": board.size},
}, indent=2) + "\n")

presets = [json.loads(path.read_text()) for path in sorted(pathlib.Path(sys.argv[4]).glob("*.json"))]
(dist / "boards.json").write_text(json.dumps({
    "boards": [{"tested": preset["tested"], "board": preset["board"]}
               for preset in sorted(presets, key=lambda preset: preset["order"]) if not preset.get("example")],
}, indent=2) + "\n")
PYTHON
ls -l "$dist"
