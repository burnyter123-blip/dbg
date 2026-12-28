#!/usr/bin/env python3
import re
import struct
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
FONTS = REPO / "app/assets/fonts"
TARGET = HERE.parent / "components/core/screen_assets.bin"

FIRST, LAST = 32, 126
TEXT_FONTS = [(11, 500), (16, 600), (19, 600)]
SMALL_ICONS = ["bluetooth", "monitor", "hardDrive", "wifi"]
BIG_ICONS = ["keyboard", "mousePointer2", "trash2", "check", "triangleAlert", "hardDrive"]


def levels(image):
    return [[(value * 15 + 127) // 255 for value in image.crop((0, y, image.width, y + 1)).getdata()] for y in range(image.height)]


def pack(rows):
    data = bytearray()
    for row in rows:
        row = row + [0] * (len(row) % 2)
        for at in range(0, len(row), 2):
            data.append(row[at] << 4 | row[at + 1])
    return data


def text_font(size, weight):
    font = ImageFont.truetype(str(FONTS / "Geist.ttf"), size, layout_engine=ImageFont.Layout.BASIC)
    font.set_variation_by_axes([weight])
    return font


def glyphs(font, data):
    table = bytearray([sum(font.getmetrics())])
    for code in range(FIRST, LAST + 1):
        character = chr(code)
        advance = round(font.getlength(character))
        box = font.getbbox(character)
        if box is None or box[2] <= box[0] or box[3] <= box[1]:
            table += struct.pack("<BBbbBH", 0, 0, 0, 0, advance, 0)
            continue
        width, height = box[2] - box[0], box[3] - box[1]
        image = Image.new("L", (width, height), 0)
        ImageDraw.Draw(image).text((-box[0], -box[1]), character, font=font, fill=255)
        table += struct.pack("<BBbbBH", width, height, box[0], box[1], advance, len(data))
        data += pack(levels(image))
    return table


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
    source = Image.open(HERE / "mark.png").convert("RGBA").getchannel("A")
    source = source.crop(source.getbbox())
    side = max(source.size)
    square = Image.new("L", (side, side), 0)
    square.paste(source, ((side - source.width) // 2, (side - source.height) // 2))
    return square.resize((size, size), Image.LANCZOS)


def main():
    table, data = bytearray(), bytearray()
    for size, weight in TEXT_FONTS:
        table += glyphs(text_font(size, weight), data)
    codes = icon_codes()
    images = [icon(codes[name], 14) for name in SMALL_ICONS] + [mark(15)]
    images += [icon(codes[name], 24) for name in BIG_ICONS] + [mark(34)]
    for image in images:
        table += struct.pack("<BBH", image.width, image.height, len(data))
        data += pack(levels(image))
    if len(data) > 0xFFFF:
        sys.exit("The pictures do not fit into 64 KB.")
    TARGET.write_bytes(table + data)
    print(f"{len(data)} bytes of pictures")


main()
