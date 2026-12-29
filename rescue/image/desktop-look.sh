#!/bin/sh
set -eu
kvantum=$1 lucide=$2 names=$3 share=$4/usr/share

mkdir -p "$share/Kvantum/rescue" "$share/fonts/rescue"
colours='s/#15539e/#4a4a4a/Ig; s/#1b1b1b/#2c2c2c/Ig; s/#0a0a0a/#2c2c2c/Ig; s/#1e1e1e/#171717/Ig; s/#373737/#2c2c2c/Ig
    s/#353535/#262626/Ig; s/#2d2d2d/#1c1c1c/Ig; s/#282828/#1c1c1c/Ig; s/#393939/#303030/Ig; s/#eeeeec/#fafafa/Ig; s/#3a90eb/#fafafa/Ig'
sed "$colours" "$kvantum/KvGnomeDark.svg" > "$share/Kvantum/rescue/rescue.svg"
sed "$colours
    s/=white\$/=#fafafa/
    s/^\(inactive\.\)\?window\.color=.*/\1window.color=#171717/
    s/^\(inactive\.\)\?base\.color=.*/\1base.color=#111111/
    s/^\(inactive\.\)\?alt\.base\.color=.*/\1alt.base.color=#151515/
    s/^button\.color=.*/button.color=#262626/
    s/^\(inactive\.\)\?highlight\.color=.*/\1highlight.color=#3a3a3a/
    s/^link\.color=.*/link.color=#4cc38a/
    s/^link\.visited\.color=.*/link.visited.color=#b0b0b0/
    s/^disabled\.text\.color=.*/disabled.text.color=#6e6e6e/" "$kvantum/KvGnomeDark.kvconfig" > "$share/Kvantum/rescue/rescue.kvconfig"

python3 - "$share/fonts/rescue" <<'PYTHON'
import sys
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

for name, family in (("Geist", "Geist"), ("GeistMono", "Geist Mono")):
    for style, weight in (("Regular", 450), ("Bold", 600)):
        bold = style == "Bold"
        font = instantiateVariableFont(TTFont(f"/fonts/{name}.ttf"), {"wght": weight})
        for number in (16, 17, 25):
            font["name"].removeNames(nameID=number)
        for number, text in ((1, family), (2, style), (4, f"{family} {style}"), (6, f"{name}-{style}")):
            font["name"].setName(text, number, 3, 1, 0x409)
        font["OS/2"].usWeightClass = 700 if bold else 400
        font["OS/2"].fsSelection = 0x20 if bold else 0x40
        font["head"].macStyle = 1 if bold else 0
        font.save(f"{sys.argv[1]}/{name}-{style}.ttf")
PYTHON

theme=$share/icons/rescue
mkdir -p "$theme"
kinds=$(cut -f1 "$names" | sort -u)
printf '[Icon Theme]\nName=rescue\nInherits=hicolor\nDirectories=%s\n' "$(echo $kinds | tr ' ' ,)" > "$theme/index.theme"
for kind in $kinds; do
    mkdir "$theme/$kind"
    printf '\n[%s]\nSize=24\nMinSize=16\nMaxSize=256\nType=Scalable\n' "$kind" >> "$theme/index.theme"
done
while IFS="$(printf '\t')" read -r kind icon words; do
    for word in $words; do
        sed '/@license/d; s/currentColor/#d4d4d4/; s/stroke-width="2"/stroke-width="1.75"/' "$lucide/$icon.svg" > "$theme/$kind/$word.svg"
    done
done < "$names"
