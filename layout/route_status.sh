#!/usr/bin/env bash
# Shared read-only helpers; caller runs from layout/.
review_path() {
    local stage=$1 id path
    [[ -s checkpoints_nangate45/$stage.ckpt ]] || return 2
    id=$(grep -oE "aes_top_${stage}_[0-9]{8}_[0-9]{6}_[0-9]+" "checkpoints_nangate45/$stage.ckpt" | head -n 1) || return 2
    [[ -n "$id" ]] || return 2
    id=${id#"aes_top_${stage}_"}
    path="reports_nangate45/$stage/$id/REVIEW_STATUS.txt"
    [[ -s "$path" ]] || return 2
    printf '%s\n' "$path"
}
metric() {
    local path=$1 key=$2 n
    n=$(awk -v k="$key" '$1==k && $2=="=" && NF==3 {print $3}' "$path")
    [[ "$n" =~ ^(0|[1-9][0-9]*)$ ]] || { echo "Invalid metric $key in $path" >&2; return 2; }
    printf '%s\n' "$n"
}
ready() {
    local k n
    grep -q '^READY_FOR_FINISH_REVIEW ' "$1" || return 1
    for k in drc opens setup hold transition pg legality; do
        n=$(metric "$1" "$k") || return 1
        [[ "$n" == 0 ]] || return 1
    done
    metric "$1" cap >/dev/null
}
