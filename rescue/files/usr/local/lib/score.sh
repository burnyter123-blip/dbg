# The health of the PC as one number, for "rescue score".
#
# It is 100 less what each area costs, and an area costs as much as its worst
# finding, not the sum of them. So every point that is missing has one line that
# says why. The checks give the costs with judge:
#
#   80  the disk says that it is failing, or the memory is faulty: at most 20 left
#   60  no disk was found
#   50  a disk has lost data, or used up its reserve
#   25  a disk has bad places; the processor is at its limit of heat
#   20  a disk is worn out; the hardware reported a fault of itself
#   15  something is very hot; the battery holds less than half
#   10  a disk is far too slow; no system in the start list; the disks report errors
#    5  the battery holds less than 80 %; the network does not work; cable errors
#
# These are weights that we chose, not measurements. An area that was not checked,
# or that cannot be checked here, costs nothing and earns nothing: it is told as
# unknown, and the score says how many areas it stands for. If the disks are
# unknown, the whole is unknown too, whatever the number.

# AREA, NAME, its share of the ring, and the module that knows more.
areas='disks	Disks	24	health
memory	Memory	18	memory
heat	Heat	11	pc
battery	Battery	11	pc
speed	Disk speed	10	speed
network	Network	10	network
start	Start	8	starts
messages	Messages	8	messages'

show_score() {
    title "Health of this PC"
    local segments='' number=100 worst=-1 known=0 all=0 text='' advice='' missing='' disks=unknown overall
    while IFS=$'\t' read -r area name size module; do
        IFS=$'\t' read -r cost found words todo 2>/dev/null <"$state/score/$area" || cost=0 found=unknown words= todo=
        # A PC without a battery has no such area.
        [ "$found" = none ] && continue
        all=$((all + 1))
        [ "$area" = disks ] && disks=$found
        if [ "$found" = unknown ]; then
            missing+=", ${name,,}"
        else
            known=$((known + 1)) number=$((number - cost))
            [ "$cost" -gt 0 ] && [ "$cost" -gt "$worst" ] && worst=$cost text=$words advice=$todo
        fi
        segments+=$(printf '%s\x1f' "$name" "$size" "$found" "${words:-Not checked yet}" "$module" "$cost")$'\n'
    done <<<"$areas"
    [ "$number" -lt 0 ] && number=0
    if [ "$number" -le 50 ]; then overall=fail; elif [ "$number" -lt 90 ]; then overall=care; else overall=good; fi
    if [ "$known" = 0 ]; then
        number='' overall=unknown text="Nothing was checked yet"
    elif [ "$worst" = -1 ]; then
        text="No problems found"
        [ "$disks" = unknown ] && overall=unknown advice="But the disks do not tell how they are."
    fi
    emit score "$number" "$overall" "$text" "$advice" "$known of $all areas checked${missing:+. Unknown: ${missing#, }}"
    while IFS=$'\x1f' read -r name size found words module cost; do
        [ -z "$name" ] || emit segment "$name" "$size" "$found" "$words" "$module" "$cost"
    done <<<"$segments"
    emit hint "100 less the points of each area. An area costs as much as its worst finding. What is unknown is not counted, neither as good nor as bad."
}

# The score is a job like the checks, and the last one to end starts it.
update_score() {
    for _ in $(seq 50); do
        case $(rescue-job start score 2>/dev/null) in running*) sleep .1 ;; *) return ;; esac
    done
}
