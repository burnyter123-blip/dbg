#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$here/../website/flasher/flasher.wasm}

compiler=
for candidate in "${CLANG:-}" clang clang-20 clang-19 clang-18 clang-17 clang-16 clang-15 clang-14; do
    if [ -n "$candidate" ] && command -v "$candidate" > /dev/null; then
        compiler=$candidate
        break
    fi
done
if [ -z "$compiler" ]; then
    echo "clang is missing. It builds the flasher for the website, together with wasm-ld of lld." >&2
    exit 1
fi

"$compiler" --target=wasm32 -std=c11 -O2 -Wall -Wextra -Werror \
    -nostdlib -ffreestanding -fno-builtin -fvisibility=hidden \
    -Wl,--no-entry -Wl,--export-dynamic -Wl,--export=__heap_base -Wl,-z,stack-size=65536 -Wl,--strip-all \
    -o "$out" "$here/flasher.c" "$here/hash.c" "$here/card.c" "$here/wasm.c"
