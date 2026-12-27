FROM rust:1.99.0-slim-trixie AS ui
RUN rustup target add x86_64-unknown-linux-musl \
    && apt-get update && apt-get install -y --no-install-recommends libjpeg-turbo-progs
COPY ui/ /source/rescue/ui/
COPY boot/theme.txt /boot-files/
COPY --from=brand logo/logo-paper.png /source/brand/logo/
COPY --from=fonts Geist.ttf GeistMono.ttf /source/app/assets/fonts/
RUN cd /source/rescue/ui && cargo build --release --locked \
    && cp /source/target/rescue-ui/x86_64-unknown-linux-musl/release/rescue-ui /usr/local/bin/rescue-ui \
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
        --without-libvhdi --without-libvmdk --without-libbfio CFLAGS=-O2 CXXFLAGS=-O2 \
    && make -j"$(nproc)" -C tsk
COPY tools/deleted/ /tools/deleted/
RUN gcc -O2 -Wall -Werror -I/sleuthkit -c /tools/deleted/deleted.c -o /tmp/deleted.o \
    && g++ -static -s /tmp/deleted.o /sleuthkit/tsk/.libs/libtsk.a -o /usr/local/bin/rescue-deleted

FROM debian:trixie-slim AS programs
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev
COPY tools/ /tools/
RUN build="gcc -static -O2 -Wall -Werror -s" \
    && $build /tools/copy/copy.c -o /usr/local/bin/rescue-copy \
    && $build /tools/job/job.c -o /usr/local/bin/rescue-job \
    && $build /tools/blocks/blocks.c -o /usr/local/bin/rescue-blocks \
    && $build /tools/pack/pack.c -o /usr/local/bin/rescue-pack \
    && $build /tools/wipe/wipe.c -o /usr/local/bin/rescue-wipe \
    && $build -pthread /tools/load/load.c -o /usr/local/bin/rescue-load

FROM debian:trixie-slim AS system
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        initramfs-tools zstd
COPY rootfs/etc/initramfs-tools/ /etc/initramfs-tools/
COPY --from=ui /usr/local/bin/rescue-ui /usr/local/bin/rescue-ui
RUN apt-get install -y --no-install-recommends \
        linux-image-amd64 live-boot live-boot-initramfs-tools rsync \
        systemd-sysv dbus udev kmod kbd login \
        dhcpcd iproute2 iputils-ping curl ca-certificates openssh-client cifs-utils nfs-common firmware-linux-free \
        fdisk gdisk parted dosfstools exfatprogs e2fsprogs btrfs-progs xfsprogs ntfs-3g f2fs-tools \
        lvm2 mdadm cryptsetup-bin dislocker \
        testdisk gddrescue partclone smartmontools nvme-cli hdparm sdparm wimtools chntpw libevtx-utils \
        efibootmgr dmidecode pciutils usbutils lshw memtester eject \
        nano less file tree htop pv xz-utils bzip2 unzip 7zip tmux procps psmisc \
    && apt-get clean
COPY rootfs/ /
COPY --from=agent rdbg-linux-x86_64.com /usr/local/bin/rdbg
COPY --from=programs /usr/local/bin/rescue-copy /usr/local/bin/rescue-job /usr/local/bin/rescue-blocks \
    /usr/local/bin/rescue-pack /usr/local/bin/rescue-wipe /usr/local/bin/rescue-load /usr/local/bin/
COPY --from=sleuthkit /usr/local/bin/rescue-deleted /usr/local/bin/
RUN chmod 755 /usr/local/bin/rdbg /usr/local/sbin/* \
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
        /usr/bin/ruby* /usr/bin/*3.3 /usr/lib/ruby /usr/lib/x86_64-linux-gnu/ruby /usr/share/rubygems-integration /usr/bin/dislocker-find \
        /usr/sbin/xfs_scrub* /usr/lib/x86_64-linux-gnu/libicu* \
    && : > /etc/machine-id

FROM debian:trixie-slim AS image
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        squashfs-tools dosfstools mtools fdisk shim-signed grub-efi-amd64-signed grub-pc-bin grub-common \
        memtest86+ console-setup xkb-data python3-minimal binutils
COPY boot/ /boot-files/
COPY --from=ui /pictures/ /pictures/
COPY make_image.sh split.py packs /
COPY --from=system / /system
RUN sh /make_image.sh

FROM scratch
COPY --from=image /out/ /
