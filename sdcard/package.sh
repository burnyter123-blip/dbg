#!/bin/sh
# Writes the files of the card as assets of a release to dist/sdcard, with card.json, which says where
# each belongs. The website sends them to the card, see website/flasher/card.mjs.
# Needs the agents from ../release/agents.sh and the rescue system from ../rescue/build.sh.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
dist=$here/../dist/sdcard
# Not in /tmp, which is often in memory.
card=$(mktemp -d "$here/card.XXXXXX")
trap 'rm -rf "$card"' EXIT

"$here/make_card.sh" "$card"
rm -rf "$dist"
mkdir -p "$dist"
python3 - "$card" "$dist" <<'PYTHON'
import hashlib
import json
import pathlib
import sys

card, dist = map(pathlib.Path, sys.argv[1:])
files = []
for source in sorted(path for path in card.rglob("*") if path.is_file()):
    # Assets have no directories.
    target = dist / source.name
    if target.exists() or source.name == "card.json":
        sys.exit(f"package.sh: two files are called {source.name}")
    with source.open("rb") as content:
        sha256 = hashlib.file_digest(content, "sha256").hexdigest()
    files.append({"path": source.relative_to(card).as_posix(), "file": source.name,
                  "size": source.stat().st_size, "sha256": sha256})
    source.rename(target)
(dist / "card.json").write_text(json.dumps({"files": files}, indent=2) + "\n")
PYTHON
ls -l "$dist"
