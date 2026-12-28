#!/bin/sh
set -eu
cd "$(dirname "$0")"
clang --target=wasm32 -std=c11 -O2 -Wall -Wextra -Werror \
    -nostdlib -ffreestanding -fno-builtin -fvisibility=hidden \
    -Wl,--no-entry -Wl,--export-dynamic -Wl,--export=__heap_base -Wl,-z,stack-size=65536 -Wl,--strip-all \
    -o ../website/flasher/flasher.wasm flasher.c hash.c card.c wasm.c
