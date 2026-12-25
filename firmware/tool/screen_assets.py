#!/usr/bin/env python3
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
FONTS = REPO / "app/assets/fonts"
TARGET = HERE.parent / "components/core"

FIRST, LAST = 32, 126
TEXT_FONTS = {"SMALL": (11, 500), "LARGE": (19, 600)}
ICONS = {
    "bluetooth": "bluetooth",
    "monitor": "monitor",
    "card": "hardDrive",
    "wifi": "wifi",
    "keyboard": "keyboard",
    "mouse": "mousePointer2",
    "trash": "trash2",
    "check": "check",
    "alert": "triangleAlert",
    "phone": "smartphone",
    "download": "download",
    "globe": "globe",
}
ICON_SIZES = {"": 14, "big": 30}
MARK_SIZES = {"mark": 15, "mark_big": 34}
WINDOWS = 9


def levels(image):
    return [[(value * 15 + 127) // 255 for value in image.crop((0, y, image.width, y + 1)).getdata()] for y in range(image.height)]


def pack(rows):
    data = bytearray()
    for row in rows:
        row = row + [0] * (len(row) % 2)
        for at in range(0, len(row), 2):
            data.append(row[at] << 4 | row[at + 1])
    return data


class Store:
    def __init__(self):
        self.data = bytearray()

    def add(self, rows):
        offset = len(self.data)
        self.data += pack(rows)
        return offset


def text_font(size, weight):
    font = ImageFont.truetype(str(FONTS / "Geist.ttf"), size)
    font.set_variation_by_axes([weight])
    return font


def glyphs(font, store):
    ascent, descent = font.getmetrics()
    lines = []
    for code in range(FIRST, LAST + 1):
        character = chr(code)
        advance = round(font.getlength(character))
        box = font.getbbox(character)
        if box is None or box[2] <= box[0] or box[3] <= box[1]:
            lines.append(f"    {{0, 0, 0, 0, {advance}, 0}},")
            continue
        width, height = box[2] - box[0], box[3] - box[1]
        image = Image.new("L", (width, height), 0)
        ImageDraw.Draw(image).text((-box[0], -box[1]), character, font=font, fill=255)
        offset = store.add(levels(image))
        lines.append(f"    {{{width}, {height}, {box[0]}, {box[1]}, {advance}, {offset}}},")
    return ascent + descent, lines


def icon_codes():
    text = (REPO / "app/lib/ui/icons.dart").read_text()
    return {name: int(code, 16) for name, code in re.findall(r"static const (\w+) = IconData\(0x([0-9a-f]+), fontFamily: 'Lucide'\)", text)}


def icon(code, size):
    scale = 4
    font = ImageFont.truetype(str(FONTS / "Lucide.ttf"), size * scale)
    image = Image.new("L", (size * scale, size * scale), 0)
    ImageDraw.Draw(image).text((size * scale / 2, size * scale / 2), chr(code), font=font, fill=255, anchor="mm")
    return image.resize((size, size), Image.LANCZOS)


def mark(size):
    source = Image.open(REPO / "brand/logo/mark-paper.png").convert("RGBA").getchannel("A")
    source = source.crop(source.getbbox())
    side = max(source.size)
    square = Image.new("L", (side, side), 0)
    square.paste(source, ((side - source.width) // 2, (side - source.height) // 2))
    return square.resize((size, size), Image.LANCZOS)


def windows(size):
    image = Image.new("L", (size, size), 0)
    half = (size - 1) // 2
    draw = ImageDraw.Draw(image)
    for x in (0, half + 1):
        for y in (0, half + 1):
            draw.rectangle((x, y, x + half - 1, y + half - 1), fill=255)
    return image


def main():
    store = Store()
    header = [
        "#pragma once",
        "",
        "#include <stdint.h>",
        "",
        f"#define ASSET_FIRST_CHARACTER {FIRST}",
        f"#define ASSET_LAST_CHARACTER {LAST}",
        "",
        "typedef struct {",
        "    uint8_t width, height;",
        "    int8_t left, top;",
        "    uint8_t advance;",
        "    uint16_t offset;",
        "} asset_glyph_t;",
        "",
        "typedef struct {",
        "    uint8_t line_height;",
        f"    asset_glyph_t glyphs[{LAST - FIRST + 1}];",
        "} asset_font_t;",
        "",
        "typedef struct {",
        "    uint8_t width, height;",
        "    uint16_t offset;",
        "} asset_image_t;",
        "",
        "extern const uint8_t ASSET_DATA[];",
    ]
    source = ['#include "screen_assets.h"', ""]
    for name, (size, weight) in TEXT_FONTS.items():
        line_height, lines = glyphs(text_font(size, weight), store)
        header.append(f"extern const asset_font_t ASSET_FONT_{name};")
        source += [f"const asset_font_t ASSET_FONT_{name} = {{{line_height}, {{", *lines, "}};", ""]
    images = {}
    codes = icon_codes()
    for suffix, size in ICON_SIZES.items():
        for name, lucide in ICONS.items():
            images["_".join(part for part in (name, suffix) if part)] = icon(codes[lucide], size)
    for name, size in MARK_SIZES.items():
        images[name] = mark(size)
    images["windows"] = windows(WINDOWS)
    for name, image in images.items():
        offset = store.add(levels(image))
        header.append(f"extern const asset_image_t ASSET_{name.upper()};")
        source.append(f"const asset_image_t ASSET_{name.upper()} = {{{image.width}, {image.height}, {offset}}};")
    if len(store.data) > 0xFFFF:
        sys.exit("The pictures do not fit into 64 KB.")
    source += ["", "const uint8_t ASSET_DATA[] = {"]
    for at in range(0, len(store.data), 24):
        source.append("    " + ", ".join(str(byte) for byte in store.data[at:at + 24]) + ",")
    source.append("};")
    (TARGET / "include/screen_assets.h").write_text("\n".join(header) + "\n")
    (TARGET / "screen_assets.c").write_text("\n".join(source) + "\n")
    print(f"{len(store.data)} bytes of pictures")


main()
