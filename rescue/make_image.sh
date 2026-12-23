#!/bin/sh
# Runs in the container of the Dockerfile: packs /system into a drive image
# that starts on UEFI (also with Secure Boot) and BIOS PCs.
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
mksquashfs /system $files/live/filesystem.squashfs -comp xz -b 1M -Xbcj x86 -processors 4 -mem 1G -no-progress -quiet

# The names under which shim looks for GRUB and GRUB for its menu.
cp /usr/lib/shim/shimx64.efi.signed $files/EFI/BOOT/BOOTX64.EFI
cp /usr/lib/shim/mmx64.efi.signed $files/EFI/BOOT/mmx64.efi
cp /usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed $files/EFI/BOOT/grubx64.efi
cp /boot-files/grub.cfg $files/EFI/debian/grub.cfg
cp /boot/memtest86+x64.efi $files/live/memtest.efi
cp /boot/memtest86+x64.bin $files/live/memtest.bin
cp /boot-files/syslinux.cfg $files/syslinux.cfg
for module in menu.c32 chain.c32 libutil.c32 libcom32.c32; do
    cp /usr/lib/syslinux/modules/bios/$module $files/
done

image=/out/rescue.img
offset=1048576
size=$(( $(du -sm $files | cut -f1) + 8 ))
truncate -s "$((size + 1))M" $image
echo 'start=2048, type=c, bootable' | sfdisk -q $image
mkfs.vfat -F 32 -s 2 -n RDBG-RESCUE --offset 2048 $image $((size * 1024)) >/dev/null
mcopy -s -Q -i $image@@$offset $files/* ::
syslinux --install --offset $offset $image
dd if=/usr/lib/syslinux/mbr/mbr.bin of=$image bs=440 count=1 conv=notrunc status=none
du -sh $files/live/*
