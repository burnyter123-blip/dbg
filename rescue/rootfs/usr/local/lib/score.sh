areas='disks	Disks	24	health
memory	Memory	18	memory
heat	Heat	11	pc
battery	Battery	11	pc
speed	Disk speed	10	speed
network	Network	10	network
start	Start	8	starts
messages	Messages	8	messages
stress	Stress test	12	stress'

show_score() {
    title "Health of this PC"
    local segments='' number=100 worst=-1 known=0 all=0 text='' advice='' missing='' disks=unknown overall
    while IFS=$'\t' read -r area name size module; do
        [ "$area" = stress ] && [ ! -e "$run/score/stress" ] && continue
        IFS=$'\t' read -r cost found words todo 2>/dev/null <"$run/score/$area" || cost=0 found=unknown words= todo=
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

update_score() {
    for _ in $(seq 50); do
        case $(rescue-job start score 2>/dev/null) in running*) sleep .1 ;; *) return ;; esac
    done
}
