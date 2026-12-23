# The rescue system, see build.sh.

FROM debian:trixie-slim AS system
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        initramfs-tools zstd
COPY files/etc/initramfs-tools/ /etc/initramfs-tools/
RUN apt-get install -y --no-install-recommends \
        linux-image-amd64 live-boot live-boot-initramfs-tools rsync \
        systemd-sysv dbus udev kmod kbd login \
        dhcpcd iproute2 iputils-ping curl ca-certificates openssh-client cifs-utils nfs-common firmware-linux-free \
        fdisk gdisk parted dosfstools exfatprogs e2fsprogs btrfs-progs xfsprogs ntfs-3g f2fs-tools \
        lvm2 mdadm cryptsetup-bin dislocker \
        testdisk gddrescue partclone smartmontools nvme-cli hdparm sdparm wimtools chntpw \
        efibootmgr dmidecode pciutils usbutils lshw memtester eject \
        nano less file tree htop pv xz-utils bzip2 unzip 7zip tmux procps psmisc \
    && apt-get clean
COPY files/ /
COPY --from=agent rdbg /usr/local/bin/rdbg
RUN chmod 755 /usr/local/bin/rdbg /usr/local/sbin/release-dongle \
    && passwd -l root \
    && systemctl enable rdbg.service release-dongle.service \
    && systemctl mask getty@tty1.service systemd-firstboot.service apt-daily.timer apt-daily-upgrade.timer \
        mdcheck_start.timer mdcheck_continue.timer mdmonitor-oneshot.timer e2scrub_all.timer e2scrub_reap.service xfs_scrub_all.timer fstrim.timer \
        dpkg-db-backup.timer nvmf-autoconnect.service \
        smartmontools.service nfs-client.target rpcbind.service rpcbind.socket \
    && cd /lib/modules/*/kernel \
    && rm -rf sound drivers/gpu drivers/media drivers/net/wireless drivers/infiniband drivers/isdn drivers/iio \
        drivers/staging drivers/comedi drivers/accel net/wireless net/mac80211 net/bluetooth drivers/bluetooth \
    && depmod "$(ls /lib/modules)" \
    && update-initramfs -u \
    && rm -rf /var/lib/apt/lists/* /var/cache/* /var/log/* /usr/share/doc /usr/share/man /usr/share/locale \
        /usr/lib/python3* /tmp/* \
    && : > /etc/machine-id

FROM debian:trixie-slim AS image
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        squashfs-tools dosfstools mtools fdisk syslinux syslinux-common shim-signed grub-efi-amd64-signed \
        memtest86+ console-setup xkb-data
COPY boot/ /boot-files/
COPY make_image.sh /
COPY --from=system / /system
RUN sh /make_image.sh

FROM scratch
COPY --from=image /out/ /
