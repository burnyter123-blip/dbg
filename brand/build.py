#!/usr/bin/env python3
"""Draws all logos, app icons and marketing images from mark.py.

    python3 -m venv VENV && VENV/bin/pip install skia-pathops fonttools
    (cd ../app && flutter test tool/screenshots.dart)     # the pictures of the app
    VENV/bin/python build.py

Also needs ImageMagick and Google Chrome or Chromium (set $CHROME).
"""

import os
import subprocess
import tempfile
from pathlib import Path

from mark import INK, PAPER, YELLOW, outline, svg_path, text

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
FONT = ROOT / "app/assets/fonts/Geist.ttf"
CHROME = os.environ.get("CHROME", "google-chrome")
ANDROID = ROOT / "app/android/app/src/main/res"
LINUX = ROOT / "app/linux/packaging"
APPLICATION = "dev.gnm.rdbg_app"

HEADLINE = "Fix the PC<br>from your phone"
DESCRIPTION = "Plug in the dongle and get the screen, terminal, files, keyboard and mouse of the PC."


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def svg(width, height, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:g} {height:g}">{body}</svg>\n'


def shape(path, colour, place=""):
    return f'<path{place} fill="{colour}" fill-rule="evenodd" d="{svg_path(path)}"/>'


def mark(colour, width=100):
    return svg(100, 100, shape(outline(100, width), colour))


def icon(width=58, radius=23):
    field = f'<rect width="100" height="100" rx="{radius}" fill="{YELLOW}"/>'
    return svg(100, 100, field + shape(outline(100, width), INK))


def logo(colour):
    letters, width = text(FONT, "rdbg", 118, 600, -0.045)
    return svg(124 + width + 4, 112, shape(outline(100, 100), colour)
               + shape(letters, colour, ' transform="translate(122 86)"'))


def render(jobs):
    """Pages of HTML as PNG files: (path, width, height, HTML)."""
    with tempfile.TemporaryDirectory() as directory:
        for number, (path, width, height, html) in enumerate(jobs):
            page = Path(directory) / f"{number}.html"
            page.write_text(html)
            path.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(
                [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                 "--allow-file-access-from-files", "--default-background-color=00000000",
                 f"--user-data-dir={directory}/profile", f"--window-size={width},{height}",
                 f"--screenshot={path}", page.as_uri()],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["convert", path, "-strip", "-define", "png:compression-level=9", path], check=True)


def picture(content, size):
    return f"<style>*{{margin:0}}svg{{display:block;width:{size}px}}</style>{content}"


def page(style, body):
    return f"""<!doctype html><meta charset="utf-8"><style>
@font-face{{font-family:Geist;src:url({FONT.as_uri()});font-weight:100 900}}
*{{margin:0;box-sizing:border-box}}
body{{background:{YELLOW};color:{INK};font-family:Geist;overflow:hidden;position:relative;height:100vh}}
h1{{text-wrap:balance;font-weight:600;letter-spacing:-.045em;line-height:1}}
p{{text-wrap:balance;font-weight:450;letter-spacing:-.012em;line-height:1.38}}
.screen{{position:absolute;background:{INK};overflow:hidden}}
.screen img{{display:block;width:100%}}
.pointer{{position:absolute}}
.pointer svg{{display:block;overflow:visible;filter:drop-shadow(0 .5vw .8vw #17171640)}}
.pointer path:first-child{{stroke:{YELLOW};stroke-width:3.4;stroke-linejoin:round}}
{style}</style>{body}"""


def screenshot(name):
    return f'<img src="{(HERE / "screens" / f"{name}.png").as_uri()}">'


def phone(x, y, width, name):
    border = width * 0.026
    return (f'<div class="screen" style="left:{x}px;top:{y}px;width:{width}px;padding:{border}px;'
            f'border-radius:{width * 0.13}px"><div style="overflow:hidden;border-radius:{width * 0.105}px">'
            f"{screenshot(name)}</div></div>")


def pointer(x, y, width):
    """With its tip at a point."""
    layers = shape(outline(has_holes=False), YELLOW) + shape(outline(), INK)
    return f'<div class="pointer" style="left:{x}px;top:{y}px;width:{width}px">{svg(100, 100, layers)}</div>'


def wide(width, height, unit, body, headline=7.1):
    """The logo, the headline and the description at the left."""
    return page(
        f".text{{position:absolute;left:{6 * unit}px;top:0;height:{height}px;width:{52 * unit}px;"
        f"display:flex;flex-direction:column;justify-content:center}}"
        f".text>svg{{height:{4.6 * unit}px;align-self:flex-start;margin-bottom:{5 * unit}px}}"
        f"h1{{font-size:{headline * unit}px}}p{{font-size:{2.05 * unit}px;margin-top:{2.8 * unit}px;width:{36 * unit}px}}",
        f'<div class="text">{logo(INK)}<h1>{HEADLINE}</h1><p>{DESCRIPTION}</p></div>{body}')


def marketing():
    output = HERE / "marketing"
    jobs = []

    # Google Play: 1024 x 500. Social media and code hosts: 1280 x 640.
    for name, width, height in [("feature-graphic", 1024, 500), ("social-preview", 1280, 640)]:
        unit = width / 100
        body = phone(63.5 * unit, 5 * unit, 27 * unit, "phone-home-light") + pointer(79.5 * unit, 27.6 * unit, 15 * unit)
        jobs.append((output / f"{name}.png", width, height, wide(width, height, unit, body)))

    # Videos and articles, with the app on a computer.
    unit = 19.2
    desktop = (f'<div class="screen" style="left:{54 * unit}px;top:{8.6 * unit}px;width:{62 * unit}px;'
               f'border-radius:{.9 * unit}px;box-shadow:0 0 0 {.45 * unit}px {INK}">{screenshot("desktop-light")}</div>')
    body = desktop + phone(79 * unit, 17.5 * unit, 17 * unit, "phone-claude-light") + pointer(62.4 * unit, 15.4 * unit, 10.5 * unit)
    jobs.append((output / "thumbnail.png", 1920, 1080, wide(1920, 1080, unit, body, 6)))

    # Google Play: pictures of the app.
    captions = [
        ("home", "Everything on the PC, on your phone"),
        ("terminal", "Type in its terminal"),
        ("files", "Copy files to it and back"),
        ("claude", "Or let Claude look for the problem"),
    ]
    for number, (name, caption) in enumerate(captions, 1):
        html = page(
            "h1{position:absolute;left:84px;right:84px;top:120px;font-size:104px}",
            f"<h1>{caption}</h1>" + phone(140, 440, 800, f"phone-{name}-light"))
        jobs.append((output / f"store-{number}-{name}.png", 1080, 1920, html))
    return jobs


def logos():
    output = HERE / "logo"
    jobs = []
    for name, colour in [("ink", INK), ("paper", PAPER)]:
        write(output / f"mark-{name}.svg", mark(colour))
        write(output / f"logo-{name}.svg", logo(colour))
        jobs.append((output / f"mark-{name}.png", 1024, 1024, picture(mark(colour), 1024)))
        jobs.append((output / f"logo-{name}.png", 1600, 480, picture(logo(colour), 1600)))
    write(output / "icon.svg", icon())
    jobs.append((output / "icon.png", 1024, 1024, picture(icon(), 1024)))
    # Google Play rounds the corners itself.
    jobs.append((output / "play-store-icon.png", 512, 512, picture(icon(radius=0), 512)))
    return jobs


def vector(size, viewport, width):
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Made by brand/build.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{size}dp"
    android:height="{size}dp"
    android:viewportWidth="{viewport}"
    android:viewportHeight="{viewport}">
    <path
        android:fillColor="{{colour}}"
        android:fillType="evenOdd"
        android:pathData="{svg_path(outline(viewport, width))}" />
</vector>
"""


def app_icons():
    # Launchers cut the icon to their own shape, but never the middle 66 dp.
    write(ANDROID / "drawable/ic_launcher_foreground.xml", vector(108, 108, 40).format(colour=INK))
    write(ANDROID / "drawable/ic_notification.xml", vector(24, 24, 20).format(colour="#FFFFFF"))

    icons = LINUX / "icons/hicolor"
    write(icons / f"scalable/apps/{APPLICATION}.svg", icon())
    # The mark is larger where there are few pixels.
    sizes = {16: 74, 24: 72, 32: 68, 48: 64, 64: 60, 128: 58, 256: 58}
    return [(icons / f"{size}x{size}/apps/{APPLICATION}.png", size, size, picture(icon(width), size))
            for size, width in sizes.items()]


def windows_icon():
    pictures = [LINUX / f"icons/hicolor/{size}x{size}/apps/{APPLICATION}.png" for size in (16, 24, 32, 48, 64, 256)]
    subprocess.run(["convert", *pictures, ROOT / "rdbg/crates/rdbg-agent/rdbg.ico"], check=True)


def web_mark():
    write(ROOT / "rdbg/crates/rdbg-hub/src/icon.svg", icon().strip())


if __name__ == "__main__":
    render(logos() + app_icons() + marketing())
    windows_icon()
    web_mark()
