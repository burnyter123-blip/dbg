# The rescue system, see build.sh.

FROM debian:trixie-slim AS programs
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev python3-pil
COPY drawing/ /drawing/
COPY splash/ /splash/
COPY interface/ /interface/
COPY copy/ /copy/
COPY job/ /job/
COPY blocks/ /blocks/
COPY boot/theme.txt /boot-files/
COPY --from=brand logo/logo-paper.png /brand/logo/
COPY --from=fonts Geist.ttf GeistMono.ttf Lucide.ttf /fonts/
RUN mkdir /pictures && cd /drawing && python3 pictures.py boot /pictures \
    && python3 pictures.py splash /splash/pictures.h && python3 pictures.py interface /interface/pictures.h \
    && build="gcc -static -O2 -Wall -Werror -s -I/drawing" \
    && $build /splash/splash.c drawing.c -lm -o /usr/local/bin/splash \
    && $build /interface/*.c drawing.c -lm -o /usr/local/bin/interface \
    && $build /copy/copy.c -o /usr/local/bin/rescue-copy \
    && $build /job/job.c -o /usr/local/bin/rescue-job \
    && $build /blocks/blocks.c -o /usr/local/bin/rescue-blocks

FROM debian:trixie-slim AS system
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        initramfs-tools zstd
COPY files/etc/initramfs-tools/ /etc/initramfs-tools/
COPY --from=programs /usr/local/bin/splash /usr/local/bin/splash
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
COPY files/ /
COPY --from=agent rdbg /usr/local/bin/rdbg
COPY --from=programs /usr/local/bin/interface /usr/local/bin/rescue-copy /usr/local/bin/rescue-job /usr/local/bin/rescue-blocks /usr/local/bin/
RUN chmod 755 /usr/local/bin/rdbg /usr/local/sbin/* \
    && passwd -l root \
    && systemctl enable rdbg.service release-dongle.service splash-end.service interface.service getty@tty2.service \
    && systemctl mask getty@tty1.service systemd-firstboot.service apt-daily.timer apt-daily-upgrade.timer \
        mdcheck_start.timer mdcheck_continue.timer mdmonitor-oneshot.timer e2scrub_all.timer e2scrub_reap.service xfs_scrub_all.timer fstrim.timer \
        dpkg-db-backup.timer nvmf-autoconnect.service \
        smartmontools.service nfs-client.target rpcbind.service rpcbind.socket \
    && cd /lib/modules/*/kernel \
    && rm -rf sound drivers/gpu drivers/media drivers/net/wireless drivers/infiniband drivers/isdn drivers/iio \
        drivers/staging drivers/comedi drivers/accel net/wireless net/mac80211 net/bluetooth drivers/bluetooth \
        # What only data centres and other computers than PCs have.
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
    && rm -rf /var/lib/apt/lists/* /var/cache/* /var/log/* /usr/share/doc /usr/share/man /usr/share/locale \
        /usr/lib/python3* /usr/bin/python3* /usr/bin/pydoc3* /usr/lib/udev/hwdb.d /tmp/* \
        /usr/bin/ruby* /usr/lib/ruby /usr/lib/x86_64-linux-gnu/ruby /usr/share/rubygems-integration /usr/bin/dislocker-find \
        /usr/sbin/xfs_scrub* /usr/lib/x86_64-linux-gnu/libicu* \
    && : > /etc/machine-id

FROM debian:trixie-slim AS image
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        squashfs-tools dosfstools mtools fdisk shim-signed grub-efi-amd64-signed grub-pc-bin grub-common \
        memtest86+ console-setup xkb-data
COPY boot/ /boot-files/
COPY --from=programs /pictures/ /pictures/
COPY make_image.sh /
COPY --from=system / /system
RUN sh /make_image.sh

FROM scratch
COPY --from=image /out/ /
