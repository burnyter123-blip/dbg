#!/bin/sh
set -eu

files=/files
mkdir -p $files/live $files/EFI/BOOT $files/EFI/debian /out
cp /system/boot/vmlinuz-* $files/live/vmlinuz
cp /system/boot/initrd.img-* $files/live/initrd
rm -rf /system/boot/* /system/.dockerenv /system/vmlinuz* /system/initrd.img*
echo rescue > /system/etc/hostname
echo '127.0.0.1 localhost rescue' > /system/etc/hosts
: > /system/etc/resolv.conf
ckbcomp -layout de -variant nodeadkeys > /system/etc/rescue.kmap
mkdir -p /system/media/dongle
squash() { mksquashfs "$1" "$2" -comp xz -b 1M -Xbcj x86 -processors 4 -mem 1G -no-progress -quiet; }

python3 /split.py /system /packs /packed
grep -v '^ ' /packs | while IFS="$(printf '\t')" read -r name words; do
    pack=/out/rescue-$name.pack
    squash "/packed/$name" "$pack"
    printf '%s\t%s\t%s\t%s\n' "$name" "$(stat -c %s "$pack")" "$(sha256sum "$pack" | cut -d' ' -f1)" "$words"
done >/system/usr/local/share/rescue/packs
squash /system $files/live/filesystem.squashfs

cp /usr/lib/shim/shimx64.efi.signed $files/EFI/BOOT/BOOTX64.EFI
cp /usr/lib/shim/mmx64.efi.signed $files/EFI/BOOT/mmx64.efi
cp /usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed $files/EFI/BOOT/grubx64.efi
cp /boot-files/grub.cfg $files/EFI/debian/grub.cfg
cp /boot/memtest86+x64.efi $files/live/memtest.efi
cp /boot/memtest86+x64.bin $files/live/memtest.bin
mkdir -p $files/boot
cp /pictures/* $files/boot/
cp /usr/share/grub/unicode.pf2 $files/boot/unicode.pf2
modules=/usr/lib/grub/i386-pc
grub-mkimage -O i386-pc -d $modules -o /core.img -p '(hd0,msdos1)/EFI/debian' \
    biosdisk part_msdos fat normal configfile linux linux16 chain boot echo test font \
    gfxterm gfxterm_background gfxmenu jpeg vbe vga video video_bochs video_cirrus all_video halt reboot

image=/out/rescue.img
offset=1048576
size=$(( $(du -sm $files | cut -f1) + 8 ))
truncate -s "$((size + 1))M" $image
echo 'start=2048, type=c, bootable' | sfdisk -q $image
mkfs.vfat -F 32 -s 2 -n RDBG-RESCUE --offset 2048 $image $((size * 1024)) >/dev/null
mcopy -s -Q -i $image@@$offset $files/* ::
[ "$(stat -c %s /core.img)" -lt $((offset - 512)) ]
dd if=$modules/boot.img of=$image bs=440 count=1 conv=notrunc status=none
dd if=/core.img of=$image bs=512 seek=1 conv=notrunc status=none
du -sh $files/live/* /out/*
