"""Draws everything the loading screen shows from the brand's logo and font.

pictures.py header OUT.h        logo and letters for splash.c
pictures.py boot DIRECTORY      the still pictures GRUB shows before

Both use the same layout and the same letters, so that the change from the boot
loader to splash.c cannot be seen.
"""
import sys
from PIL import Image, ImageDraw, ImageFont

BRAND, FONT = "/brand/logo/logo-paper.png", "/fonts/Geist.ttf"
# Pure greys: the decoder of GRUB would give a hint of colour another tint.
PAGE, INK, FAINT, TRACK = [(level,) * 3 for level in (17, 250, 142, 44)]
LOGO_WIDTH, SIZES, LETTERS = 230, (18, 14), [chr(code) for code in range(32, 127)]
# How far the bar is when the kernel, and then the initramfs, have been loaded.
STEPS = (0, 11, 20)
MODES = ((1920, 1080), (1280, 1024), (1280, 800), (1280, 720), (1024, 768), (800, 600))
STATUS, FOOTER = "Loading the rescue system", "Nothing on this PC is changed. Keep the dongle plugged in."


def logo(scale):
    alpha = Image.open(BRAND).convert("RGBA").getchannel("A")
    alpha = alpha.crop(alpha.getbbox())
    width = LOGO_WIDTH * scale
    return alpha.resize((width, round(alpha.height * width / alpha.width)), Image.LANCZOS)


def face(size):
    """All letters side by side, and where each begins."""
    font = ImageFont.truetype(FONT, size)
    font.set_variation_by_axes([450])
    height = round(size * 1.4)
    places, x = [], 0
    for letter in LETTERS:
        places.append((x, round(font.getlength(letter))))
        x += round(font.getlength(letter)) + 4
    strip = Image.new("L", (x, height))
    draw = ImageDraw.Draw(strip)
    for letter, (place, _) in zip(LETTERS, places):
        draw.text((place + 2, round(size * 1.05)), letter, 255, font, anchor="ls")
    return strip, places


def header(path):
    with open(path, "w") as out:
        def array(name, image):
            out.write(f"static const unsigned char {name}[] = {{{','.join(map(str, image.tobytes()))}}};\n")
        for scale in (1, 2):
            mask = logo(scale)
            array(f"logo_{scale}", mask)
            out.write(f"#define LOGO_{scale} {{logo_{scale}, {mask.width}, {mask.height}}}\n")
            for name, size in zip(("large", "small"), SIZES):
                strip, places = face(size * scale)
                array(f"{name}_{scale}_letters", strip)
                rows = ",".join(f"{{{x},{advance}}}" for x, advance in places)
                out.write(f"static const struct face {name}_{scale} = "
                          f"{{{name}_{scale}_letters, {strip.width}, {strip.height}, {{{rows}}}}};\n")


def text(page, words, face_, y, color):
    strip, places = face_
    chosen = [places[ord(letter) - 32] for letter in words]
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
        text(page, STATUS, face(SIZES[0]), middle + 48, INK)
        text(page, FOOTER, face(SIZES[1]), height - 60, FAINT)
    return page


def boot(directory):
    for width, height in MODES:
        for step, percent in enumerate((None, *STEPS)):
            name = "menu" if percent is None else step - 1
            screen(width, height, percent).save(f"{directory}/{width}x{height}-{name}.jpg", quality=92, subsampling=0)
        with open("/boot-files/theme.txt") as theme, open(f"{directory}/{width}x{height}.txt", "w") as out:
            out.write(theme.read().replace("MODE", f"{width}x{height}"))


{"header": header, "boot": boot}[sys.argv[1]](sys.argv[2])
