FROM --platform=$BUILDPLATFORM rust:1.99.0-slim-trixie AS ui
ARG TARGETARCH
ENV CARGO_TARGET_I686_UNKNOWN_LINUX_MUSL_LINKER=i686-linux-gnu-gcc
RUN rustup target add x86_64-unknown-linux-musl i686-unknown-linux-musl \
    && apt-get update && apt-get install -y --no-install-recommends libjpeg-turbo-progs gcc-i686-linux-gnu libc6-dev-i386-cross
COPY ui/ /source/rescue/ui/
COPY image/boot/theme.txt /boot-files/
COPY --from=fonts Geist.ttf GeistMono.ttf /source/app/assets/fonts/
RUN case "$TARGETARCH" in 386) target=i686-unknown-linux-musl ;; *) target=x86_64-unknown-linux-musl ;; esac \
    && cd /source/rescue/ui && cargo build --release --locked --target "$target" \
    && cp "/source/target/rescue-ui/$target/release/rescue-ui" /usr/local/bin/rescue-ui \
    && mkdir /stills /pictures && rescue-ui stills /stills \
    && for still in /stills/*.ppm; do \
        cjpeg -quality 92 -sample 1x1 "$still" > "/pictures/$(basename "$still" .ppm).jpg"; \
    done \
    && for menu in /pictures/*-menu.jpg; do \
        mode=$(basename "$menu" -menu.jpg); \
        sed "s/MODE/$mode/" /boot-files/theme.txt > "/pictures/$mode.txt"; \
    done

FROM debian:trixie-slim AS sleuthkit
RUN sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get install -y --no-install-recommends g++ make dpkg-dev autoconf automake libtool pkg-config \
    && cd /tmp && apt-get source sleuthkit && mv sleuthkit-*/ /sleuthkit && cd /sleuthkit && ./bootstrap \
    && ./configure --disable-java --disable-shared --disable-multithreading --without-afflib --without-libewf \
        --without-libvhdi --without-libvmdk --without-libbfio CFLAGS="-O2 -D_FILE_OFFSET_BITS=64" CXXFLAGS="-O2 -D_FILE_OFFSET_BITS=64" \
    && make -j"$(nproc)" -C tsk
COPY tools/common.h tools/deleted.c /tools/
RUN gcc -O2 -Wall -Werror -D_FILE_OFFSET_BITS=64 -I/sleuthkit -c /tools/deleted.c -o /tmp/deleted.o \
    && g++ -static -s /tmp/deleted.o /sleuthkit/tsk/.libs/libtsk.a -o /usr/local/bin/rescue-deleted

FROM debian:trixie-slim AS programs
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev
COPY tools/ /tools/
RUN for tool in blocks copy job load pack wipe; do \
        gcc -static -pthread -O2 -Wall -Werror -s -D_FILE_OFFSET_BITS=64 "/tools/$tool.c" -o "/usr/local/bin/rescue-$tool" || exit 1; \
    done

FROM --platform=$BUILDPLATFORM rust:1.99.0-slim-trixie AS builders
COPY image/split.rs image/desktop-look.rs /
RUN for name in split desktop-look; do rustc --edition 2024 -O -o "/usr/local/bin/$name" "/$name.rs" || exit 1; done

FROM --platform=$BUILDPLATFORM debian:trixie-slim AS look
ENV DEBIAN_FRONTEND=noninteractive
ADD --checksum=sha256:55faf332b704730797ac13af8158324f35ac6e700076f9850c537d342a21ee58 https://registry.npmjs.org/lucide-static/-/lucide-static-1.96.0.tgz /lucide.tgz
RUN apt-get update && apt-get install -y --no-install-recommends python3-fonttools qt-style-kvantum-themes && tar xzf /lucide.tgz
COPY --from=fonts Geist.ttf GeistMono.ttf /fonts/
COPY --from=builders /usr/local/bin/desktop-look /usr/local/bin/
COPY image/desktop-icons /
RUN desktop-look /usr/share/Kvantum/KvGnomeDark /package/icons /desktop-icons /look \
    && fonts=/look/usr/share/fonts/rescue && mkdir -p "$fonts" \
    && for font in Geist GeistMono; do for weight in 400 600; do \
        python3 -m fontTools varLib.instancer "/fonts/$font.ttf" "wght=$weight" --update-name-table -o "$fonts/$font-$weight.ttf" || exit 1; \
    done; done

FROM debian:trixie-slim AS system
ARG TARGETARCH
ENV DEBIAN_FRONTEND=noninteractive
COPY image/debian12.sources /etc/apt/sources.list.d/
RUN apt-get update && apt-get install -y --no-install-recommends \
        initramfs-tools zstd
COPY rootfs/etc/initramfs-tools/ /etc/initramfs-tools/
COPY --from=ui /usr/local/bin/rescue-ui /usr/local/bin/rescue-ui
RUN case "$TARGETARCH" in 386) kernel=686 ;; *) kernel=amd64 ;; esac \
    && apt-get install -y --no-install-recommends \
        "linux-image-$kernel" live-boot live-boot-initramfs-tools rsync \
        systemd-sysv dbus udev kmod kbd login \
        dhcpcd iproute2 iputils-ping curl ca-certificates openssh-client cifs-utils nfs-common firmware-linux-free \
        fdisk gdisk parted dosfstools exfatprogs e2fsprogs btrfs-progs xfsprogs ntfs-3g f2fs-tools \
        lvm2 mdadm cryptsetup-bin dislocker \
        testdisk gddrescue partclone smartmontools nvme-cli hdparm sdparm wimtools chntpw libevtx-utils \
        efibootmgr dmidecode pciutils usbutils lshw memtester eject \
        nano less file tree htop pv xz-utils bzip2 unzip 7zip tmux procps psmisc \
    && apt-get clean
RUN apt-get install -y --no-install-recommends \
        xserver-xorg-core xserver-xorg-video-fbdev xserver-xorg-input-libinput x11-xkb-utils openbox \
        lxqt-panel lxqt-qtplugin pcmanfm-qt qterminal qt6-style-kvantum qt6-svg-plugins gvfs udisks2 polkitd \
        partitionmanager featherpad lximage-qt lxqt-archiver qps firefox-esr \
    && apt-get clean \
    && pam-auth-update --package --remove systemd \
    && systemctl disable udisks2.service \
    && cd /var/lib/dpkg/info && rm -f *.symbols *.md5sums *.shlibs *.templates keyboard-configuration.config
COPY desktop/ /
COPY --from=look /look/ /
COPY rootfs/ /
COPY --from=agent rdbg-linux-x86.com rdbg-linux-x86_64.com /agents/
COPY --from=programs /usr/local/bin/ /usr/local/bin/
COPY --from=sleuthkit /usr/local/bin/ /usr/local/bin/
RUN case "$TARGETARCH" in 386) agent=x86 ;; *) agent=x86_64 ;; esac \
    && mv "/agents/rdbg-linux-$agent.com" /usr/local/bin/rdbg && rm -r /agents \
    && chmod 755 /usr/local/bin/rdbg /usr/local/sbin/* \
    && passwd -l root \
    && systemctl enable rdbg.service release-dongle.service splash-end.service interface.service rescue-packs.service getty@tty2.service \
    && systemctl mask getty@tty1.service systemd-firstboot.service apt-daily.timer apt-daily-upgrade.timer \
        mdcheck_start.timer mdcheck_continue.timer mdmonitor-oneshot.timer e2scrub_all.timer e2scrub_reap.service xfs_scrub_all.timer fstrim.timer \
        dpkg-db-backup.timer nvmf-autoconnect.service systemd-hwdb-update.service ldconfig.service \
        lvm2-monitor.service blk-availability.service smartmontools.service nfs-client.target rpcbind.service rpcbind.socket \
    && cd /lib/modules/*/kernel \
    && rm -rf sound drivers/gpu drivers/media drivers/net/wireless drivers/infiniband drivers/isdn drivers/iio \
        drivers/staging drivers/comedi drivers/accel net/wireless net/mac80211 net/bluetooth drivers/bluetooth \
        drivers/xen drivers/vhost drivers/vfio drivers/vdpa drivers/target drivers/w1 drivers/slimbus drivers/soundwire \
        drivers/net/can drivers/net/wwan drivers/net/ieee802154 drivers/net/hamradio \
        drivers/net/ethernet/mellanox drivers/net/ethernet/chelsio drivers/net/ethernet/qlogic drivers/net/ethernet/netronome \
        drivers/net/ethernet/cavium drivers/net/ethernet/sfc drivers/net/ethernet/huawei drivers/net/ethernet/pensando \
        drivers/net/ethernet/fungible drivers/net/ethernet/amazon drivers/net/ethernet/emulex drivers/net/ethernet/brocade \
        drivers/net/ethernet/cisco drivers/net/ethernet/broadcom/bnx2x drivers/net/ethernet/broadcom/bnxt \
        drivers/net/ethernet/intel/ice \
        drivers/scsi/lpfc drivers/scsi/qla2xxx drivers/scsi/qla4xxx drivers/scsi/bfa drivers/scsi/bnx2fc drivers/scsi/bnx2i \
        drivers/scsi/csiostor drivers/scsi/cxgbi drivers/scsi/qedf drivers/scsi/qedi drivers/scsi/fnic drivers/scsi/elx \
        drivers/scsi/be2iscsi \
        fs/ocfs2 fs/gfs2 fs/dlm fs/ceph fs/afs fs/coda fs/orangefs fs/nfsd fs/ubifs fs/jffs2 fs/smb/server \
        net/netfilter net/ipv4/netfilter net/ipv6/netfilter net/bridge net/sched net/sctp net/tipc net/ceph net/rds \
        net/openvswitch net/batman-adv net/rxrpc net/nfc net/can net/mac802154 net/ieee802154 net/smc \
    && depmod "$(ls /lib/modules)" \
    && cd / \
    && rm -f /usr/share/initramfs-tools/hooks/lvm2 /usr/share/initramfs-tools/hooks/mdadm /usr/share/initramfs-tools/hooks/btrfs \
        /usr/share/initramfs-tools/hooks/crypt* /usr/share/initramfs-tools/hooks/dmsetup \
    && sed -i 's/^auto_add_modules net$/:/' /usr/share/initramfs-tools/hooks/live \
    && update-initramfs -u \
    && rm /usr/local/bin/rescue-ui \
    && rm -rf /var/lib/apt/lists/* /var/cache/* /var/log/* /usr/share/doc /usr/share/man /usr/share/locale \
        /usr/lib/udev/rules.d/69-lvm.rules /usr/lib/python3* /usr/bin/python3* /usr/bin/pydoc3* /usr/lib/udev/hwdb.d /tmp/* \
        /usr/bin/ruby* /usr/bin/*3.3 /usr/lib/ruby /usr/lib/*-linux-gnu/ruby /usr/share/rubygems-integration /usr/bin/dislocker-find \
        /usr/sbin/xfs_scrub* \
    && : > /etc/machine-id

FROM --platform=$BUILDPLATFORM debian:trixie-slim AS pack
ENV DEBIAN_FRONTEND=noninteractive
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends \
        squashfs-tools console-setup xkb-data binutils
COPY image/packs /
COPY --from=builders /usr/local/bin/split /usr/local/bin/split-system
COPY --from=system / /system
RUN <<'SCRIPT'
set -eu
case "$TARGETARCH" in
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
. /system/etc/default/keyboard
ckbcomp -layout "${XKBLAYOUT%%,*}" -variant "${XKBVARIANT%%,*}" > /system/etc/rescue.kmap
mkdir -p /system/media/dongle
squash() { mksquashfs "$1" "$2" -comp xz -b 1M -Xbcj x86 -processors 4 -mem 1G -no-progress -quiet; }

split-system /system /packs /packed
grep -v '^ ' /packs | while IFS="$(printf '\t')" read -r name words needs; do
    pack=/out/$prefix-$name.pack
    squash "/packed/$name" "$pack"
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$(stat -c %s "$pack")" "$(sha256sum "$pack" | cut -d' ' -f1)" "$([ -n "$needs" ] && echo asked || echo always)" "$words"
done >/system/usr/local/share/rescue/packs
squash /system /out/live/filesystem.squashfs
SCRIPT
COPY --from=ui /pictures/ /out/pictures/

FROM scratch AS parts
COPY --from=pack /out/ /

FROM debian:trixie-slim AS image
ENV DEBIAN_FRONTEND=noninteractive
COPY image/debian12.sources /etc/apt/sources.list.d/
RUN dpkg --add-architecture i386 && apt-get update && apt-get install -y --no-install-recommends \
        xorriso dosfstools mtools shim-signed grub-efi-amd64-signed grub-pc-bin grub-common memtest86+ \
    && cd /tmp && apt-get download shim-signed:i386 grub-efi-ia32-signed:i386 \
    && for package in *.deb; do dpkg -x "$package" /i386; done
COPY image/boot/ /boot-files/
COPY --from=systems / /parts
RUN <<'SCRIPT'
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
SCRIPT

FROM scratch
COPY --from=image /out/ /
