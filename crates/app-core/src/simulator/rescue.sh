#!/bin/bash
here=$(dirname "$0")
jobs=$here/jobs

say() { local IFS=$'\t'; printf '%s\n' "$*"; }

modules() {
    say version 1
    say module score score "Health" "Health of this PC" heart-pulse ask "" "Looking at the results" "" ""
    say module pc check "This PC" "This PC" monitor auto "Check again" "Checking" "" ""
    say module hardware check "Hardware" "Hardware" cpu auto "Check again" "Checking" "" ""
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
    say module recover recover "Recover files" "Recover lost files" file-search ask "Save" "Recovering" "" \
        "Finds deleted files and lost volumes, and saves them to a USB disk or a network share. The searched disk is only read."
    say module clone clone "Clone disk" "Clone a disk" copy ask "Clone" "Cloning" "" \
        "Copies a whole disk to another one, or to an image on a USB disk or a network share, and back. The source is only read."
    say module crashes page "Windows crashes" "Why did Windows crash" grid2x2 open "Look again" "Reading the log of Windows" "" ""
    say module repair repair "Repair Linux" "Repair a Linux that does not start" life-buoy ask "Repair" "Repairing" "" \
        "Installs its boot loader again. It writes to the disk of this PC, and it asks first."
    say module password password "Reset password" "Reset a Windows or Linux password" lock ask "Reset" "Resetting" "" \
        "Sets a new password for an account on this PC. Open an encrypted disk with its key first. It writes to the disk, and it asks first."
    say module stress stress "Stress test" "Stress test" flame ask "Start" "Testing" "" \
        "Loads the processor and the memory for some time, and watches the heat. For a PC that crashes at random. Nothing is written to its disks."
    say module erase erase "Erase disk" "Erase a disk for good" eraser ask "Erase" "Erasing" "" \
        "Erases all of a disk, so that nobody can bring its files back. For a PC that is sold or thrown away."
}

check() {
    sleep .4
    case $1 in
        score) score ;;
        pc)
            say title "This PC"
            say row Model "Example Laptop 14"
            say row Serial EX4MPL3
            say row Processor "Example CPU, 8 threads"
            say row Memory "15.5 GB usable"
            say row Start "UEFI, Secure Boot on"
            say part Heat "" thermometer
            say meter Processor "54 °C" 54 good "Fine. Its limit is 100 °C."
            say part Battery "" battery-medium
            say meter Battery "holds 74% of when it was new" 74 care "37.0 of 50.0 Wh. It is used up by the usual measure of 80%, and does not last long."
            say meter Charge 81% 81 "" "Discharging."
            say summary-care "The battery holds only 74%" "" ;;
        hardware)
            say title Hardware
            say part Processor "Example CPU" cpu
            say row Cores "4, with 8 threads"
            say row Clock "up to 4.2 GHz, now 2.8 GHz"
            say row Virtualization "on, for virtual machines"
            say part Memory "15.5 GB usable" memory-stick
            say row "Slot 1" "8 GB DDR4, 3200 MT/s, Example"
            say row "Slot 2" "8 GB DDR4, 3200 MT/s, Example"
            say row "At most" "64 GB in 2 slots, says the BIOS"
            say part Mainboard "Example Board" circuit-board
            say row Model "Example Laptop 14"
            say row Serial EX4MPL3
            say row BIOS "Example 1.47, 9 Feb 2024"
            say row Start "UEFI, Secure Boot on"
            say row TPM "version 2.0"
            say part Battery "Example" battery-medium
            say meter Capacity "74% of when it was new" 74 care "37.0 of 50.0 Wh."
            say row Cycles "412 times charged and used"
            say part Graphics "" monitor
            say row Card "Example Graphics"
            say row Screen "1920 × 1080, as the BIOS has set it"
            say part Network "" network
            say row Cable "Example Ethernet"
            say row Wi-Fi "Example Wi-Fi 6"
            say part "USB devices" 1 usb
            say row "USB 2" "Example Camera"
            say more "All cards and chips"
            say raw "VGA compatible controller" "Example Graphics"
            say raw "Ethernet controller" "Example Ethernet"
            say summary-row "Example CPU, 16 GB" ;;
        health)
            say title "Disk health"
            say part "Disk 1" "Example SSD, 512 GB, nvme0n1" hard-drive
            say condition 88 good Healthy "88% of the writes it is built for are left."
            say meter Heat "41 °C" 58 good "Fine. It should stay below 70 °C."
            say meter Wear "12% used" 12 good "Counts what was written, against what the maker promised."
            say meter Reserve "100% left" 100 good "Spare cells that take over when others wear out. Below 10% the disk gives a warning."
            say meter Written "42 TB" "" "" "As much as the whole disk, 82 times."
            say meter "Running for" "1.1 years" "" "" "9,214 hours switched on. For an SSD the written data says more than the age."
            say more "All values of the disk"
            say raw "Percentage used" 12
            say raw "Power on hours" 9214
            say part "Disk 2" "Example HDD, 1 TB, sda" hard-drive
            say condition "" fail Failing "Copy its data before anything else."
            say meter Heat "39 °C" 65 good "Fine. It should stay below 60 °C."
            say meter "Running for" "4.8 years" 70 good "41,877 hours switched on. About half of all hard disks run longer than 6 to 7 years."
            say meter "Bad places" "1,864 places" "" care "The disk replaced them with spare ones. More of them often follow."
            say meter Unreadable "24 places" "" fail "What was stored there cannot be read any more."
            say more "All values of the disk"
            say raw "5 Reallocated Sector Ct" "1864, rated 1, limit 36"
            say raw "197 Current Pending Sector" "24, rated 100, limit 0"
            say summary-fail "Disk 2 is failing" "Copy its data before anything else." ;;
        disks)
            say title "Disks and what is on them"
            say part "Disk 1" "Example SSD, 512 GB, nvme0n1" hard-drive
            say map "Example SSD, 512 GB" 512000000000
            say piece nvme0n1p1 104857600 boot "FAT, 100 MB, starts the PC" 31 SYSTEM
            say piece nvme0n1p2 300000000000 windows "NTFS, 279 GB" 64 Windows
            say piece nvme0n1p3 180000000000 linux "ext4, 168 GB" 22 linux
            say piece "" 31895142400 free "Free, 30 GB" "" ""
            say part "Disk 2" "Example HDD, 1 TB, sda" hard-drive
            say map "Example HDD, 1 TB" 1000000000000
            say piece sda1 1000000000000 locked "BitLocker, locked, 931 GB" "" ""
            say summary-row "2 disks, 4 volumes, 1 locked" ;;
        network)
            say title "Network"
            say hop Cable good "Connected to eno1, 1000 Mbit/s"
            say hop Address good 192.168.1.42/24
            say hop Router good "192.168.1.1 answers"
            say hop Internet good Reachable
            say hop Names good "Names of websites are found (DNS)"
            say summary-good "Connected, the internet works" ;;
        speed)
            sleep 3
            say title "Disk speed"
            say meter "Disk 1, Example SSD, 512 GB" "2140 MB/s" 61 good "Normal for an NVMe SSD."
            say meter "Disk 2, Example HDD, 1 TB" "11 MB/s" 1 care "Far too slow for a hard disk."
            say part "To compare" "" gauge
            say scale "A usual hard disk" "150 MB/s" 4
            say scale "A usual SATA SSD" "550 MB/s" 15
            say scale "A usual NVMe SSD" "3500 MB/s" 100
            say summary-care "Disk 2 is far too slow" "Look at its health." ;;
        memory)
            say title "Memory"
            for step in 0 3 6 9 12 15 18; do
                say progress $((step * 100 / 18)) "$step of 18 tests"
                sleep .7
            done
            say meter Result "no errors" 100 good "Tested were 1024 MB. The full test of all memory is in the start menu of the dongle."
            say summary-good "No errors in 1024 MB" ;;
        starts)
            say title "What this PC starts"
            say entry 1 "USB HDD: rdbg" "" "Started this system"
            say entry 2 "Windows Boot Manager" good "Starts when the dongle is unplugged"
            say entry 3 debian "" ""
            say entry 4 "PXE network" unknown "Switched off"
            say summary-row "First: Windows Boot Manager" ;;
        messages)
            say title "Problems the hardware reported"
            say group Disk 2 care "A disk did not answer or could not read. Look at Disk health and check its cable."
            say more "Show the messages"
            say raw "ata2.00: failed command: READ FPDMA QUEUED"
            say raw "critical medium error, dev sda, sector 918273"
            say summary-care "Reported: disk" "" ;;
        crashes)
            say title "Why did Windows crash"
            say event "20 Dec 2026" fail "Crash 0x7A KERNEL_DATA_INPAGE_ERROR" "at 14:02" \
                "Windows could not read its data from the disk. Look at Disk health and check the cable of the disk."
            say event "18 Dec 2026" care "Switched off without warning" "at 09:31" "The PC lost its power, or it hung and was switched off by hand."
            say hint "One crash can have many causes. The same one again and again is a sign."
            say summary-fail "Windows could not read from its disk" "" ;;
    esac
}

score() {
    local number=100 known=0 all=0 missing='' areas='' name size state cost module text
    while IFS='|' read -r name size state cost module text; do
        all=$((all + 1))
        if [ "$(cat "$jobs/$module/state" 2>/dev/null)" = ended ]; then
            known=$((known + 1)) number=$((number - cost))
        else
            state=unknown cost=0 text="Not checked yet" missing+=", ${name,,}"
        fi
        areas+=$(say segment "$name" "$size" "$state" "$text" "$module" "$cost")$'\n'
    done <<'END'
Disks|24|fail|80|health|Disk 2 is failing
Memory|18|good|0|memory|No errors in 1024 MB
Heat|11|good|0|pc|Nothing is too hot
Battery|11|care|5|pc|The battery holds only 74%
Disk speed|10|care|10|speed|Disk 2 is far too slow
Network|10|good|0|network|Connected, the internet works
Start|8|good|0|starts|First: Windows Boot Manager
Messages|8|care|10|messages|Reported: disk
END
    say title "Health of this PC"
    say score $((number < 0 ? 0 : number)) fail "Disk 2 is failing" "Copy its data before anything else." \
        "$known of $all areas checked${missing:+. Unknown: ${missing#, }}"
    printf %s "$areas"
    say hint "100 less the points of each area. An area costs as much as its worst finding. What is unknown is not counted, neither as good nor as bad."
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

recover() {
    read -r mode device rest <"$jobs/recover/args"
    case $mode in
        deleted)
            say mode deleted "$device" Windows
            for count in 214 1820 4377; do say progress "" "$count files found so far"; sleep .5; done
            case $device in
                *p3) say unnamed "ext4 does not keep the names of deleted files. Search by content instead." ;;
                *) say found 4391 210 all; say ready ;;
            esac ;;
        save)
            say mode save "$device" Windows
            say folder "Recovered files" "${rest%% *}"
            say total 96000000 32
            for step in 1 2 3 4 5 6 7 8; do say done $((step * 12000000)) $((step * 4)) "Users/Anna Müller/Pictures/IMG_10$step.jpg"; sleep .5; done
            say skipped "Users/Anna Müller/Documents/Old.pst" "Only its beginning can be read."
            say partly 2
            say writing
            sleep .3
            say finished 31 1
            say ready ;;
        content)
            say mode content "$device" Windows
            say folder "Recovered files" "${rest%% *}"
            for step in 1 2 3 4 5 6 7 8 9; do
                say progress $((step * 11)).3
                say counts $((step * 143)) pictures $((step * 100)) documents $((step * 31)) videos $((step * 2)) music 0 archives 0 other $((step * 10))
                sleep .6
            done
            say writing
            sleep .8
            say finished 1287
            say ready ;;
        lost)
            say mode lost "$device" "Example HDD, 1 TB" "$rest"
            for part in 8 31 55 82 97; do say progress $part.0; sleep .5; done
            say lost /dev/mapper/rescue-lost-sda-2048 Photos "NTFS, 640 GB, disk 2" readable "$device" 2048 1342177280 ""
            [ "$rest" = deep ] && say lost /dev/mapper/rescue-lost-sda-1400000000 "Volume without a name" "FAT, 80 GB, disk 2" damaged "$device" 1400000000 167772160 \
                "A volume that the disk lists now lies over it, so it cannot be put back. Copy its files instead."
            say finished ;;
        back)
            say mode back "$device" "Example HDD, 1 TB"
            for step in "Keeping the old partition table for an undo" "Adding “Photos”" "Looking whether it can be read"; do say step "$step"; sleep .5; done
            say ready Photos ;;
        undo)
            say mode undo "$device" "Example HDD, 1 TB"
            say step "Writing the old partition table again"
            sleep .5
            say ready ;;
    esac
}

list_deleted() {
    case $1.$2 in
        *.Users) say folder "Anna Müller" 0 4391 ;;
        music.* | archives.* | videos.*) ;;
        pictures.*/*/Pictures) say file IMG_101.jpg 4200000 whole; say file IMG_102.jpg 3900000 partly ;;
        *.*/*/Pictures) say folder "Summer 2025" 0 812; say file IMG_101.jpg 4200000 whole; say file IMG_102.jpg 3900000 partly ;;
        *.*/*/Documents) say file "Letter 1.pdf" 182000 whole; say file Taxes.xlsx 94000 whole ;;
        *.Users/*) say folder Documents 0 2; say folder Pictures 0 814 ;;
        *.) say folder Users 0 4391 ;;
    esac
    say listed
}

clone_disk() {
    say step "Looking at both disks"
    sleep 1
    say step "Copying"
    say total 238000000000
    for step in 1 2 3 4 5 6 7 8 9 10 11 12; do
        say done $((step * 19833333333)) 1650000000 $(((12 - step) * 12)) 0
        sleep .7
    done
    say step "Writing the rest to the target"
    sleep .7
    say final
    say step "Finishing"
    sleep .5
    say step "Using the whole target"
    sleep 1
    say note "Windows checks the volume when it starts the first time. Let it finish."
    say ready "The clone is ready."
}

internal=("Example SSD" "512 GB, disk 1, serial number S4EVNX0" /dev/nvme0n1)
outer=("Example USB SSD" "2 TB, disk 3 on USB, serial number 0123AB" /dev/sdc)

pieces() {
    say piece nvme0n1p1 104857600 boot "FAT, 100 MB, starts the PC" 31 SYSTEM
    say piece nvme0n1p2 300000000000 windows "NTFS, 279 GB" 64 Windows
    say piece nvme0n1p3 "$1" linux "ext4, $2" "$3" linux
}

plan_clone() {
    source=$1 target=$2
    shift 2
    case $source in
        /dev/nvme0n1) say part Source "${internal[0]}, ${internal[1]}" hard-drive ;;
        *) say part Source "${source##*/}, raw image on ${shared:-BACKUP}" file ;;
    esac
    say map "${internal[0]}, 512 GB" 512000000000
    pieces 180000000000 "168 GB" 22
    say piece "" 31895142400 free "Free, 30 GB" "" ""
    if [[ $target != /dev/* ]]; then
        say part Target "${target##*/}, a new raw image" file
    else
        say part "Target now" "${outer[0]}, ${outer[1]}" hard-drive
        say map "${outer[0]}, 2 TB" 2000000000000
        say piece sdc1 2000000000000 data "exFAT, 1.8 TB" 12 BACKUP
        say part "Target afterwards" "" hard-drive
        say map "${outer[0]}, 2 TB" 2000000000000
        if [[ " $* " = *" keep-size "* ]]; then
            pieces 180000000000 "168 GB" 22
            say piece "" 1519895142400 free "Free, 1.4 TB" "" ""
        else
            pieces 1699895142400 "1.5 TB" 2
        fi
        say grow "Use the whole target" "linux grows from 168 GB to 1.5 TB"
    fi
    if [[ " $* " = *" everything "* ]]; then
        say do "Copies every sector: 477 GB."
    else
        say do "Copies 222 GB: the used parts of the volumes, and everything else exactly."
    fi
    [[ " $* " = *" check "* ]] && say do "Compares source and target afterwards."
    if [[ $target != /dev/* ]]; then
        say lost "" "Write the image ${target##*/}?"
    else
        [[ " $* " = *" keep-size "* ]] || say do "linux grows from 168 GB to 1.5 TB."
        say note "The clone has the same ids as the original. Do not start a PC with both connected."
        say lost "Everything on ${outer[0]} (disk 3) will be lost." "Overwrite ${outer[0]} (disk 3)?"
    fi
    say agree S4EVNX0-0123AB
}

stress() {
    local length=$(($1 * 60)) second heat highest=0
    say mode "$length" "Example CPU" 8 "9.3 GB"
    for ((second = 0; second <= length; second += length / 25)); do
        heat=$((96 - 4400 / (100 + second * 1000 / length)))
        [ "$heat" -gt "$highest" ] && highest=$heat
        say now "$second" "$heat" 100 $((heat > 90 ? 94 : 100)) $((heat > 90 ? 3700 : 3900)) 4200 "$highest"
        say point "$second" "$heat" $((heat > 90 ? 94 : 100))
        sleep .4
    done
    say result good "No faults in $1 minutes" "All cores calculated right and the memory kept its content."
    say summary-good "No faults in $1 minutes" ""
}

plan_erase() {
    [ "$1" = "${internal[2]}" ] || { say error "This disk cannot be erased. It is gone, or it is the dongle."; exit 1; }
    say part "${internal[0]}" "${internal[1]}" hard-drive
    say map "${internal[0]}, 512 GB" 512000000000
    pieces 180000000000 "168 GB" 22
    say piece "" 31895142400 free "Free, 30 GB" "" ""
    say do "Tells the SSD to erase itself. This also reaches the spare parts that no PC can see."
    say do "Looks whether anything is left."
    say note "This usually takes a few minutes at most. It cannot be stopped."
    say type VNX0 "Type the last 4 characters of its serial number" "They are above, and on the label of the disk. Compare both."
    say lost "Everything on ${internal[0]} (disk 1) will be gone for good: SYSTEM, Windows, linux." "Erase ${internal[0]} (disk 1) for good?"
    say agree S4EVNX0
}

erase() {
    say step "Looking at the disk"
    sleep .8
    [ "$2 ${3^^}" = "S4EVNX0 VNX0" ] || { say error "What was typed does not fit this disk. Nothing was changed."; return; }
    say final
    say step "The SSD erases itself"
    for percent in 0 20 40 60 80 100; do say progress $percent; sleep .6; done
    say step "Looking whether anything is left"
    sleep .8
    say ready "${internal[0]} (disk 1) is empty" "712 places that had content were looked at again, and nothing was left. Installing a system makes new partitions on it."
}

open_share() {
    address=$1 user=$2 password=
    if [ -n "$3" ]; then
        IFS= read -r -t 20 password <>"$3"
        rm -f "$3"
    fi
    if [ "$password" = wrong ]; then
        say error "The share did not accept this name and password. Type them again."
    elif [ -z "$user" ] && [[ $address != */public ]]; then
        say error "The share wants a name and a password. Open it with them."
    else
        grep -qxF "$address" "$here/shares" 2>/dev/null || echo "$address" >>"$here/shares"
        list_shares | grep -F "$address"
    fi
}

list_shares() {
    number=0
    while read -r address; do
        number=$((number + 1))
        say share "$address" "/run/rescue-shares/$number" "1.2 TB free" open
    done 2>/dev/null <"$here/shares"
}

make_key() {
    key=$(mktemp -u "$here/key.XXXXXX") && mkfifo -m 600 "$key" && say key "$key"
}

sim_unlock() {
    local device=$1 key=
    [ -z "$2" ] || { IFS= read -r -t 20 key <>"$2"; rm -f "$2"; }
    [ "$key" = wrong ] && { say error "The key did not fit this volume. Check it and try again. A BitLocker recovery key is the 48 numbers from the Microsoft account or the printout."; exit 1; }
    touch "$here/unlocked"
    say open "$device" /dev/mapper/rescue-sda1 Data "NTFS, disk 2, 1 TB"
}

list_unlock() {
    if [ -e "$here/unlocked" ]; then
        say open /dev/sda1 /dev/mapper/rescue-sda1 Data "NTFS, disk 2, 1 TB"
    else
        say locked /dev/sda1 Data BitLocker "disk 2, 1 TB"
    fi
}

passwd_find() {
    say system /dev/nvme0n1p2 Windows windows "disk 1, nvme0n1p2, 300 GB"
    say account /dev/nvme0n1p2 Administrator "Windows account" windows yes
    say account /dev/nvme0n1p2 Anna "Windows account" windows no
    say system /dev/nvme0n1p3 "Debian GNU/Linux 13 (trixie)" linux "disk 1, nvme0n1p3, 180 GB"
    say account /dev/nvme0n1p3 root "Debian GNU/Linux 13 (trixie) administrator" linux yes
    say account /dev/nvme0n1p3 anna "Debian GNU/Linux 13 (trixie)" linux no
    if [ -e "$here/unlocked" ]; then
        say system /dev/mapper/rescue-sda1 Windows windows "disk 2, rescue-sda1, 1 TB"
        say account /dev/mapper/rescue-sda1 Felix "Windows account" windows no
    else
        say note /dev/sda1 "An encrypted disk is here. Open it with its key first, then its accounts appear."
    fi
}

passwd_plan() {
    say account "$2"
    case $1 in
        *nvme0n1p2 | *mapper*)
            say kind windows
            say step "Clear the password of \"$2\", so you can sign in with no password"
            say note "Windows does not let a password be set from outside in a way that holds. After this, sign in with an empty password and set a new one in Windows."
            say warning "Files encrypted by Windows (EFS) and saved secrets become unreadable: Credential Manager, saved Wi-Fi and browser passwords, and anything kept with DPAPI."
            say note "If \"$2\" signs in with a Microsoft account, clearing the local password may not let it in. Reset that online at account.microsoft.com; a local account is reset here."
            say confirm "Clear the password of \"$2\" on this Windows?" ;;
        *)
            say kind linux
            say needs-password 1
            say step "Set a new password for \"$2\" on this Linux"
            say note "The account is unlocked if it was locked, and it will be asked for the new password at the next sign-in."
            say warning "If the home folder of \"$2\" is encrypted with the login password (ecryptfs), it can no longer be opened after this."
            say confirm "Set a new password for \"$2\"?" ;;
    esac
}

mend() {
    for step in "Opening Debian GNU/Linux 13 (trixie)" "Installing GRUB" "Writing the menu of GRUB" "Saving everything"; do
        say step "$step"
        sleep .6
    done
    say ready "Debian GNU/Linux 13 (trixie)"
}

reset_pw() {
    set -- $(cat "$jobs/password/args" 2>/dev/null)
    local system=$1 account=$2 pipe=$3 password=
    [ -z "$pipe" ] || { IFS= read -r -t 20 password <>"$pipe"; rm -f "$pipe"; }
    say step "Looking at the system"
    sleep .4
    case $system in
        *nvme0n1p2)
            say step "Clearing the password of \"$account\""
            sleep .6
            say ready "The password of \"$account\" is cleared. Start Windows and sign in with no password, then set a new one." ;;
        *)
            say step "Setting the password of \"$account\""
            sleep .6
            say ready "The password of \"$account\" is set. Start the PC and sign in with the new password." ;;
    esac
}

work() {
    name=$1
    case $name in files) copy ;; repair) mend ;; clone) clone_disk ;; recover) recover ;; password) reset_pw ;; stress | erase) "$name" $(cat "$jobs/$name/args") ;; *) check "$name" ;; esac >"$jobs/$name/output"
    echo ended >"$jobs/$name/state"
    case $name in
        score | files | clone | recover | repair | password | stress | erase | crashes) ;;
        *) while [[ $(start score) == running* ]]; do sleep .1; done ;;
    esac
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
    shift
    [ "$(cat "$jobs/$name/state" 2>/dev/null)" = running ] && { say running "$name"; return; }
    case $name in
        files | clone | recover | repair | password | stress | erase)
            grep -qx running "$jobs"/{files,clone,recover,repair,password,stress,erase}/state 2>/dev/null &&
                { say error "Another tool is writing now. Wait for its end, or stop it."; exit 1; } ;;
    esac
    mkdir -p "$jobs/$name"
    printf '%s\n' "$*" >"$jobs/$name/args"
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
    [ "$1" = erase ] && grep -q ^final "$jobs/erase/output" && return
    kill -- "-$(cat "$jobs/$1/process")"
    if [ "$1" = recover ]; then
        case $(cat "$jobs/recover/args") in
            save*) say stopped 12 0 ;;
            content*) say writing; say stopped 429; say ready ;;
            *) say stopped ;;
        esac
    elif [ "$1" = stress ]; then
        say stopped
        say result good "No faults until it was stopped" "All cores calculated right and the memory kept its content."
    elif [ "$1" = erase ]; then
        say error "The erasing was stopped. Nothing was changed."
    elif [ "$1" = clone ]; then
        say error "The clone was stopped."
        say incomplete "${outer[0]} (disk 3) is not a complete clone. It has no partition table, so no PC can start from it."
    else
        say stopped 90 0
    fi >>"$jobs/$1/output"
    echo stopped >"$jobs/$1/state"
}

list() {
    case $1 in
        /run/rescue-shares/*) say folder Images 0; say file "Office PC 2026-11-02.img" 512000000000; say file readme.txt 900 ;;
        */Documents) say folder Taxes 0; say file "Letter 1.pdf" 182000; say file Old.pst 2140000000 ;;
        */Users) say folder "Anna Müller" 0; say folder Public 0 ;;
        */Users/*) say folder Desktop 0; say folder Documents 0; say folder Pictures 0; say file notes.txt 1400 ;;
        */nvme0n1p[23]) say folder Users 0; say folder Windows 0; say file pagefile.sys 8500000000 ;;
        *) ;;
    esac
}

case ${0##*/}.$1 in
    rescue.modules) modules ;;
    rescue-job.start) shift; start "$@" ;;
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
    rescue-share.list) list_shares ;;
    rescue-share.key) make_key ;;
    rescue-share.open) open_share "$2" "$3" "$4" ;;
    rescue-clone.sources)
        say disk "${internal[2]}" "${internal[0]}" "${internal[1]}"
        say disk /dev/sda "Example HDD" "1 TB, disk 2, serial number WD-X1"
        say disk "${outer[2]}" "${outer[0]}" "${outer[1]}"
        say note "Example HDD (disk 2) is failing. Clone it before anything else." ;;
    rescue-clone.targets)
        say disk "${outer[2]}" "${outer[0]}" "${outer[1]}"
        [[ $2 = /dev/* ]] && say volume /dev/sdc1 BACKUP "exFAT, 2 TB, disk 3" readable
        say suggest "Example SSD 2026-12-24.img" ;;
    rescue-stress.about)
        say processor "Example CPU" 8
        say memory "9.3 GB"
        say heat 52 100 ;;
    rescue-erase.disks) say disk "${internal[2]}" "${internal[0]}" "${internal[1]}" ;;
    rescue-erase.plan) plan_erase "$2" ;;
    rescue-clone.plan) shift; plan_clone "$@" ;;
    rescue-recover.kinds)
        say kind pictures Pictures "photos, also raw ones"
        say kind documents Documents "Office, PDF, mail"
        say kind videos Videos "films and clips"
        say kind music Music "music and recordings"
        say kind archives Archives "packed files and images of disks" ;;
    rescue-recover.sources)
        if [ "$2" != lost ]; then
            say volume /dev/nvme0n1p2 Windows "NTFS, 300 GB, disk 1" readable
            say volume /dev/nvme0n1p3 linux "ext4, 180 GB, disk 1" readable
            say volume /dev/sda1 Data "BitLocker, locked, 1 TB, disk 2" locked
        fi
        if [ "$2" != deleted ]; then
            say disk "${internal[2]}" "${internal[0]}" "512 GB, disk 1"
            say disk /dev/sda "Example HDD" "1 TB, disk 2"
        fi
        [ "$2" = lost ] || say note "SSDs usually erase deleted files for good within minutes, so there may be little left on them: ${internal[0]}, 512 GB." ;;
    rescue-recover.list) list_deleted "$3" "$4" ;;
    rescue-recover.plan)
        say name Photos
        say step "Add “Photos” to the partition table, exactly where it was found"
        say note "The files themselves are not touched. Until the rescue system is restarted, this can be undone."
        say warning "If the files matter, copy them to another disk first."
        say agree 123456-78 ;;
    rescue-repair.find)
        say system /dev/nvme0n1p3 "Debian GNU/Linux 13 (trixie)" "disk 1, nvme0n1p3, 180 GB"
        say note "sda1 is locked, so it was not looked into." ;;
    rescue-repair.plan)
        say name "Debian GNU/Linux 13 (trixie)"
        say step "Write GRUB to the EFI partition nvme0n1p1 on the disk Example SSD, 512 GB, nvme0n1"
        say step "Put Debian GNU/Linux 13 (trixie) first in the start list of the PC"
        say step "Write the menu of GRUB again" ;;
    rescue-unlock.list) list_unlock ;;
    rescue-unlock.open) sim_unlock "$2" "$3" ;;
    rescue-passwd.find) passwd_find ;;
    rescue-passwd.plan) shift; passwd_plan "$@" ;;
    reboot.* | poweroff.*) echo "The simulated PC cannot do this." ;;
    *) echo "The simulated rescue system does not know this."; exit 1 ;;
esac
