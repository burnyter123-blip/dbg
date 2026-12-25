"""Draws the logo, the letters and the icons of the rescue system.

pictures.py splash OUT.h        for splash.c
pictures.py interface OUT.h     for the interface, with more letters and icons
pictures.py boot DIRECTORY      the still pictures GRUB shows before

The boot loader and splash.c use the same layout and the same letters, so that
the change between them cannot be seen.
"""
import sys
from PIL import Image, ImageDraw, ImageFont

BRAND, FONT = "/brand/logo/logo-paper.png", "/fonts/Geist.ttf"
# Pure greys: the decoder of GRUB would give a hint of colour another tint.
PAGE, INK, FAINT, TRACK = [(level,) * 3 for level in (17, 250, 142, 44)]
LOGO_WIDTH, HEADER_WIDTH = 230, 92
ASCII = [chr(code) for code in range(32, 127)]
# File names can have any letter; these are the ones of Europe.
LETTERS = ASCII + [chr(code) for code in (*range(0xa0, 0x180), *range(0x400, 0x460), *range(0x2010, 0x2023), 0x2026, 0x20ac)]
# Name, font, size, weight, letters.
SPLASH_FACES = (("large", FONT, 18, 450, ASCII), ("small", FONT, 14, 450, ASCII))
INTERFACE_FACES = (*SPLASH_FACES[:1], ("small", FONT, 14, 450, LETTERS), ("text", FONT, 15, 500, LETTERS),
                   ("heading", FONT, 26, 600, LETTERS), ("mono", "/fonts/GeistMono.ttf", 13, 450, LETTERS),
                   ("number", "/fonts/GeistMono.ttf", 40, 500, "-0123456789"))
ICONS = {"house": 0xe0f5, "folder": 0xe0d7, "file": 0xe0c0, "windows": 0xe4ff, "repair": 0xe101, "activity": 0xe1f5,
         "terminal": 0xe20a, "restart": 0xe145, "right": 0xe06f, "left": 0xe048, "tick": 0xe06c, "alert": 0xe077,
         "fine": 0xe226, "wait": 0xe10a, "down": 0xe06d, "unknown": 0xe4b0, "disk": 0xe0ed, "cpu": 0xe0a9, "memory": 0xe445,
         "board": 0xe403, "battery": 0xe057, "monitor": 0xe11d, "network": 0xe125, "usb": 0xe356, "gauge": 0xe1bf,
         "heat": 0xe186, "health": 0xe36e, "clone": 0xe09e, "lock": 0xe10b}
# How far the bar is when the kernel, and then the initramfs, have been loaded.
STEPS = (0, 11, 20)
MODES = ((1920, 1080), (1280, 1024), (1280, 800), (1280, 720), (1024, 768), (800, 600))
STATUS, FOOTER = "Loading the rescue system", "Nothing on this PC is changed. Keep the dongle plugged in."


def logo(scale, width=LOGO_WIDTH):
    alpha = Image.open(BRAND).convert("RGBA").getchannel("A")
    alpha = alpha.crop(alpha.getbbox())
    width *= scale
    return alpha.resize((width, round(alpha.height * width / alpha.width)), Image.LANCZOS)


def face(name, size, weight, letters):
    """All letters side by side, and where each begins."""
    font = ImageFont.truetype(name, size)
    font.set_variation_by_axes([weight])
    height = round(size * 1.4)
    places, x = {}, 0
    for letter in letters:
        places[letter] = (x, round(font.getlength(letter)))
        x += round(font.getlength(letter)) + 4
    strip = Image.new("L", (x, height))
    draw = ImageDraw.Draw(strip)
    for letter, (place, _) in places.items():
        draw.text((place + 2, round(size * 1.05)), letter, 255, font, anchor="ls")
    return strip, places


def icon(code, size):
    mask = Image.new("L", (size, size))
    font = ImageFont.truetype("/fonts/Lucide.ttf", size)
    ImageDraw.Draw(mask).text((0, size), chr(code), 255, font, anchor="ls")
    return mask


def power(size):
    """The icon "power" of Lucide, which the font of the app does not have."""
    unit = size / 3
    mask = Image.new("L", (size * 8, size * 8))
    draw = ImageDraw.Draw(mask)
    line = round(1.75 * unit)
    draw.arc([round(edge * unit) for edge in (2.1, 3.1, 21.9, 22.9)], -45, 225, 255, line)
    draw.line([round(edge * unit) for edge in (12, 2.5, 12, 12)], 255, line)
    return mask.resize((size, size), Image.LANCZOS)


def header(path, faces, icons):
    with open(path, "w") as out:
        def picture(name, scale, image):
            array(f"{name}_{scale}", image)
            out.write(f"#define {name.upper()}_{scale} {{{name}_{scale}, {image.width}, {image.height}}}\n")

        def array(name, image):
            out.write(f"static const unsigned char {name}[] = {{{','.join(map(str, image.tobytes()))}}};\n")
        for scale in (1, 2):
            picture("logo", scale, logo(scale))
            for name, code in icons.items():
                picture(f"icon_{name}", scale, icon(code, 18 * scale))
            if icons:
                picture("icon_power", scale, power(18 * scale))
                picture("header", scale, logo(scale, HEADER_WIDTH))
            for name, font, size, weight, letters in faces:
                strip, places = face(font, size * scale, weight, letters)
                array(f"{name}_{scale}_pixels", strip)
                rows = ",".join(f"{{{ord(letter)},{advance},{x}}}" for letter, (x, advance) in places.items())
                out.write(f"static const struct letter {name}_{scale}_letters[] = {{{rows}}};\n"
                          f"static const struct face {name}_{scale} = {{{name}_{scale}_pixels, {strip.width}, "
                          f"{strip.height}, {len(places)}, {name}_{scale}_letters}};\n")


def text(page, words, face_, y, color):
    strip, places = face_
    chosen = [places[letter] for letter in words]
    x = (page.width - sum(advance for _, advance in chosen)) // 2
    for place, advance in chosen:
        mask = strip.crop((place, 0, place + advance + 4, strip.height))
        page.paste(color, (x - 2, y), mask)
        x += advance


def bar(page, y, percent):
    # Drawn large and made smaller, for the round ends.
    for part, color in ((100, TRACK), (percent, INK)):
        if part:
            mask = Image.new("L", (360 * 8, 6 * 8))
            ImageDraw.Draw(mask).rounded_rectangle((0, 0, 360 * 8 * part // 100 - 1, 47), 24, 255)
            page.paste(color, ((page.width - 360) // 2, y), mask.resize((360, 6), Image.LANCZOS))


def screen(width, height, percent):
    page, middle, mask = Image.new("RGB", (width, height), PAGE), height // 2, logo(1)
    page.paste(INK, ((width - mask.width) // 2, middle - 96), mask)
    if percent is not None:
        bar(page, middle + 20, percent)
        text(page, STATUS, face(*SPLASH_FACES[0][1:]), middle + 48, INK)
        text(page, FOOTER, face(*SPLASH_FACES[1][1:]), height - 60, FAINT)
    return page


def boot(directory):
    for width, height in MODES:
        for step, percent in enumerate((None, *STEPS)):
            name = "menu" if percent is None else step - 1
            screen(width, height, percent).save(f"{directory}/{width}x{height}-{name}.jpg", quality=92, subsampling=0)
        with open("/boot-files/theme.txt") as theme, open(f"{directory}/{width}x{height}.txt", "w") as out:
            out.write(theme.read().replace("MODE", f"{width}x{height}"))


if sys.argv[1] == "boot":
    boot(sys.argv[2])
elif sys.argv[1] == "splash":
    header(sys.argv[2], SPLASH_FACES, {})
else:
    header(sys.argv[2], INTERFACE_FACES, ICONS)
