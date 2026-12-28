#!/bin/sh
set -eu

mkdir -p /disc/boot /disc/EFI/debian /efi/EFI/BOOT /efi/EFI/debian /out
mv /parts/amd64/live /disc/live64
mv /parts/386/live /disc/live32
cp /parts/*/*.pack /out/
cp /parts/amd64/pictures/* /boot-files/grub.cfg /usr/share/grub/unicode.pf2 /disc/boot/
for type in bin efi; do
    cp "/boot/memtest86+x64.$type" "/disc/boot/memtest64.$type"
    cp "/boot/memtest86+ia32.$type" "/disc/boot/memtest32.$type"
done

grub-mkimage -O i386-pc-eltorito -o /disc/boot/bios.img -p /boot \
    biosdisk iso9660 normal configfile linux linux16 chain boot echo test font cpuid \
    gfxterm gfxterm_background gfxmenu jpeg vbe vga video video_bochs video_cirrus all_video halt reboot

cp /usr/lib/shim/shimx64.efi.signed /efi/EFI/BOOT/BOOTX64.EFI
cp /usr/lib/shim/mmx64.efi.signed /efi/EFI/BOOT/mmx64.efi
cp /usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed /efi/EFI/BOOT/grubx64.efi
cp /i386/usr/lib/shim/shimia32.efi.signed /efi/EFI/BOOT/BOOTIA32.EFI
cp /i386/usr/lib/grub/i386-efi-signed/grubia32.efi.signed /efi/EFI/BOOT/grubia32.efi
printf 'search --no-floppy --label --set=root RDBG-RESCUE\nconfigfile /boot/grub.cfg\n' | tee /disc/EFI/debian/grub.cfg > /efi/EFI/debian/grub.cfg
efi=/disc/boot/efi.img
truncate -s "$(($(du -sm /efi | cut -f1) + 1))M" $efi
mkfs.vfat $efi >/dev/null
mcopy -s -i $efi /efi/* ::

xorriso -as mkisofs -quiet -V RDBG-RESCUE -r -o /out/rescue.iso \
    -c boot/catalog -b boot/bios.img -no-emul-boot -boot-load-size 4 -boot-info-table \
    -eltorito-alt-boot -e boot/efi.img -no-emul-boot /disc
du -sh /disc/* /disc/live*/* /out/*
