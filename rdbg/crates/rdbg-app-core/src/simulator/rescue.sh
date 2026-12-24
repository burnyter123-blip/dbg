#!/bin/bash
# The rescue system of the simulated device: answers like the real tools, with
# invented results, and touches nothing. Works under each of their names.
here=$(dirname "$0")
jobs=$here/jobs

say() { local IFS=$'\t'; printf '%s\n' "$*"; }

modules() {
    say version 1
    say module pc check "This PC" "This PC" monitor auto "Check again" "Checking" "" ""
    say module health check "Disk health" "Disk health" heart-pulse auto "Check again" "Checking" "" ""
    say module disks check "Disks" "Disks" hard-drive auto "Check again" "Checking" "" ""
    say module network check "Network" "Network" network auto "Check again" "Checking" "" ""
    say module speed check "Disk speed" "Disk speed" gauge ask "Measure" "Measuring" "Not measured" \
        "Reads from each disk for a few seconds. Nothing is written."
    say module memory check "Memory" "Memory" memory-stick ask "Test" "Testing a part of the memory" "Not tested" \
        "Tests up to 1 GB of the memory, which takes some minutes. The full test is in the start menu of the dongle."
    say module starts check "Start entries" "What this PC starts" list-ordered auto "Check again" "Checking" "" ""
    say module messages check "Messages" "Messages of the hardware" message-square-warning auto "Check again" "Checking" "" ""
    say module files files "Rescue files" "Rescue files" folder ask "Copy" "Copying" "" \
        "Copies folders of this PC to a USB disk or a network share. The disk of the PC is only read."
    say module crashes page "Windows crashes" "Why did Windows crash" grid2x2 open "Look again" "Reading the log of Windows" "" ""
    say module repair repair "Repair Linux" "Repair a Linux that does not start" life-buoy ask "Repair" "Repairing" "" \
        "Installs its boot loader again. This is the only tool here that writes to a disk of this PC, and it asks first."
}

check() {
    sleep .4
    case $1 in
        pc)
            say title "This PC"
            say row Model "Example Laptop 14"
            say row Processor "Example CPU, 8 threads"
            say row Memory "15.5 GB usable"
            say row Start "UEFI, Secure Boot on"
            say good Battery "81% charged, holds 92% of when it was new"
            say summary-row "Example Laptop 14, 15.5 GB" ;;
        health)
            say title "Disk health"
            say part "Disk 1" "Example SSD, 512 GB"
            say good Result "healthy"
            say row "Powered on" "9214 hours"
            say part "Disk 2" "Example HDD, 1 TB"
            say fail Result "THE DISK IS FAILING"
            say fail Unreadable "24 places cannot be read"
            say row "Powered on" "41877 hours"
            say hint "Copy the files first. Do not repair anything on this disk before."
            say summary-fail "Disk 2 is failing" "Copy its files before anything else." ;;
        disks)
            say title "Disks"
            say part "Disk 1" "Example SSD, 512 GB"
            say row nvme0n1p2 "NTFS, 300 GB, Windows"
            say row nvme0n1p3 "ext4, 180 GB, linux"
            say part "Disk 2" "Example HDD, 1 TB"
            say row sda1 "BitLocker, locked, 1 TB"
            say summary-row "2 disks, 4 volumes, 1 locked" ;;
        network)
            say title "Network"
            say good Cable "plugged in, 1000 Mbit/s"
            say row Address "192.168.1.42"
            say good Internet "works"
            say summary-good "Connected, the internet works" ;;
        speed)
            sleep 3
            say title "Disk speed"
            say row "Disk 1" "2140 MB/s"
            say care "Disk 2" "11 MB/s, very slow"
            say summary-care "Disk 2 is very slow" "Look at its health." ;;
        memory)
            sleep 4
            say title "Memory"
            say good Result "no errors in the part that was tested"
            say summary-good "No errors in 1024 MB" ;;
        starts)
            say title "What this PC starts"
            say line "BootOrder: 0001,0000"
            say line "Boot0000* Windows Boot Manager"
            say line "Boot0001* debian"
            say summary-row "First: debian" ;;
        messages)
            say title "Problems the hardware reported"
            say line "ata2.00: failed command: READ FPDMA QUEUED"
            say line "critical medium error, dev sda, sector 918273"
            say summary-row "2 from the hardware" ;;
        crashes)
            say title "Why did Windows crash"
            say part "Blue screens" "in the last 30 days"
            say fail "20 Dec, 14:02" "0x7A KERNEL_DATA_INPAGE_ERROR"
            say line "Windows could not read from its disk. Look at Disk health."
            say care "18 Dec, 09:31" "Switched off without a shutdown"
            say hint "One crash can have many causes. The same one again and again is a sign."
            say summary-fail "Windows could not read from its disk" "" ;;
    esac
}

copy() {
    say folder "Rescued files"
    sleep .5
    say total 87000000 240
    for step in 1 2 3 4 5 6 7 8; do
        say done $((step * 10875000)) $((step * 30)) "/run/rescue/nvme0n1p2/Users/Anna Müller/Documents/Letter $step.pdf"
        [ $step = 3 ] && say skipped "/run/rescue/nvme0n1p2/Users/Anna Müller/Documents/Old.pst" "cannot be read"
        sleep .5
    done
    say writing
    sleep .3
    say finished 240 1
    say ready
}

mend() {
    for step in "Opening Debian GNU/Linux 13 (trixie)" "Installing GRUB" "Writing the menu of GRUB" "Saving everything"; do
        say step "$step"
        sleep .6
    done
    say ready "Debian GNU/Linux 13 (trixie)"
}

work() {
    name=$1
    case $name in files) copy ;; repair) mend ;; *) check "$name" ;; esac >"$jobs/$name/output"
    echo ended >"$jobs/$name/state"
}

state_of() { say job "$1" "$(cat "$jobs/$1/state")" $(($(date +%s) - $(cat "$jobs/$1/started"))) "$(cat "$jobs/$1/run")"; }

follow() {
    declare -A told
    greeted=
    while true; do
        for folder in "$jobs"/*/; do
            [ -e "$folder/state" ] || continue
            name=$(basename "$folder")
            run=$(cat "$folder/run") state=$(cat "$folder/state")
            [ "${told[$name.run]}" = "$run" ] || { told[$name.run]=$run told[$name.state]='' told[$name.lines]=0; }
            [ -z "${told[$name.state]}" ] && { state_of "$name"; told[$name.state]=$state; }
            count=$(wc -l <"$folder/output")
            [ "$count" -gt "${told[$name.lines]}" ] &&
                sed -n "$((told[$name.lines] + 1)),${count}s/^/out\t$name\t$run\t/p" "$folder/output"
            told[$name.lines]=$count
            [ "${told[$name.state]}" = "$state" ] || { state_of "$name"; told[$name.state]=$state; }
        done
        [ -n "$greeted" ] || { echo alive; greeted=yes; }
        sleep .2
    done
}

start() {
    name=$1
    [ "$(cat "$jobs/$name/state" 2>/dev/null)" = running ] && { say running "$name"; return; }
    mkdir -p "$jobs/$name"
    : >"$jobs/$name/output"
    date +%s >"$jobs/$name/started"
    echo $(($(cat "$jobs/$name/run" 2>/dev/null || echo 0) + 1)) >"$jobs/$name/run"
    echo running >"$jobs/$name/state"
    setsid "$here/rescue-job" work "$name" </dev/null >/dev/null 2>&1 &
    echo $! >"$jobs/$name/process"
    say started "$name"
}

stop() {
    [ "$1" = repair ] && { say error "A repair cannot be stopped."; exit 1; }
    kill -- "-$(cat "$jobs/$1/process")"
    say stopped 90 0 >>"$jobs/$1/output"
    echo stopped >"$jobs/$1/state"
}

list() {
    case $1 in
        */Documents) say folder Taxes 0; say file "Letter 1.pdf" 182000; say file Old.pst 2140000000 ;;
        */Users) say folder "Anna Müller" 0; say folder Public 0 ;;
        */Users/*) say folder Desktop 0; say folder Documents 0; say folder Pictures 0; say file notes.txt 1400 ;;
        */nvme0n1p[23]) say folder Users 0; say folder Windows 0; say file pagefile.sys 8500000000 ;;
        *) ;;
    esac
}

case ${0##*/}.$1 in
    rescue.modules) modules ;;
    rescue-job.start) start "$2" ;;
    rescue-job.stop) stop "$2" ;;
    rescue-job.follow) follow ;;
    rescue-job.work) work "$2" ;;
    rescue-files.volumes)
        say volume /dev/nvme0n1p2 Windows "NTFS, 300 GB, disk 1" readable
        say volume /dev/nvme0n1p3 linux "ext4, 180 GB, disk 1" readable
        say volume /dev/sda1 Data "BitLocker, locked, 1 TB, disk 2" locked ;;
    rescue-files.open) say place "/run/rescue/${2##*/}" ;;
    rescue-files.targets) say volume /dev/sdc1 BACKUP "exFAT, 2 TB, disk 3" readable ;;
    rescue-copy.--list) list "$2" ;;
    rescue-repair.find)
        say system /dev/nvme0n1p3 "Debian GNU/Linux 13 (trixie)" "disk 1, nvme0n1p3, 180 GB"
        say note "sda1 is locked, so it was not looked into." ;;
    rescue-repair.plan)
        say name "Debian GNU/Linux 13 (trixie)"
        say step "Write GRUB to the EFI partition nvme0n1p1 on the disk Example SSD, 512 GB, nvme0n1"
        say step "Put Debian GNU/Linux 13 (trixie) first in the start list of the PC"
        say step "Write the menu of GRUB again" ;;
    reboot.* | poweroff.*) echo "The simulated PC cannot do this." ;;
    *) echo "The simulated rescue system does not know this."; exit 1 ;;
esac
