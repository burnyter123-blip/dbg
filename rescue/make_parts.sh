#!/bin/sh
set -eu

case $1 in
    386) prefix=rescue32 ;;
    *) prefix=rescue ;;
esac
mkdir -p /out/live
cp /system/boot/vmlinuz-* /out/live/vmlinuz
cp /system/boot/initrd.img-* /out/live/initrd
rm -rf /system/boot/* /system/.dockerenv /system/vmlinuz* /system/initrd.img*
echo rescue > /system/etc/hostname
echo '127.0.0.1 localhost rescue' > /system/etc/hosts
: > /system/etc/resolv.conf
ckbcomp -layout de -variant nodeadkeys > /system/etc/rescue.kmap
mkdir -p /system/media/dongle
squash() { mksquashfs "$1" "$2" -comp xz -b 1M -Xbcj x86 -processors 4 -mem 1G -no-progress -quiet; }

python3 /split.py /system /packs /packed
grep -v '^ ' /packs | while IFS="$(printf '\t')" read -r name words; do
    pack=/out/$prefix-$name.pack
    squash "/packed/$name" "$pack"
    printf '%s\t%s\t%s\t%s\n' "$name" "$(stat -c %s "$pack")" "$(sha256sum "$pack" | cut -d' ' -f1)" "$words"
done >/system/usr/local/share/rescue/packs
squash /system /out/live/filesystem.squashfs
