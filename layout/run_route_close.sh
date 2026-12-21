#!/usr/bin/env bash
# Try repairs from the currently accepted CEL and stop unless the gate passes.
set -euo pipefail
cd "$(dirname "$0")"
source ./route_status.sh
source ./route_reviewed_repairs.sh

limit=${AES_AUTO_FIX_MAX_DRC:-500}
attempt_limit=${AES_ROUTE_CLOSE_MAX_ATTEMPTS:-24}
[[ "$limit" =~ ^[1-9][0-9]{0,4}$ && "$attempt_limit" =~ ^[1-9][0-9]{0,2}$ ]] ||
    { echo 'Invalid route closure limits' >&2; exit 2; }

base=$(review_path route)
summary="$(dirname "$base")/ROUTE_CLOSURE_STATUS.txt"
status() { printf '%s\n' "$*" | tee -a "$summary"; }
status "CLOSURE_START: route=$base"

source_stage=route
report=$base
if [[ -s checkpoints_nangate45/route_fix.ckpt ]]; then
    source_stage=route_fix
    report=$(review_path route_fix)
fi
for key in opens setup hold transition pg legality; do
    if [[ $(metric "$report" "$key") != 0 ]]; then
        status "CLOSURE_BLOCKED: $key is nonzero in $report"
        exit 2
    fi
done
drc=$(metric "$report" drc)
if (( drc > limit )); then
    status "CLOSURE_BLOCKED: $drc DRC exceeds the repair limit of $limit"
    exit 2
fi

strategies=(
    auto_clip:cluster auto_clip:all auto_clip:cluster_reverse auto_clip:reverse
    auto_sweep:isolated
    auto_relayer:cluster auto_relayer:cluster_reverse detail_high:default
    auto_move:away_1_listed auto_move:opposite_1_listed
    auto_move:away_1 auto_move:opposite_1 auto_move:away_4 auto_move:opposite_4
    auto_refine:cluster detail:default
)
index=0
if [[ "$source_stage" == route ]]; then index=-1; fi
profile_report=

for ((attempt=1; attempt<=attempt_limit && drc>0; attempt++)); do
    options=(AES_ROUTE_FIX_ITERATIONS=10 AES_ROUTE_FIX_BOX= AES_ROUTE_FIX_NETS=
        AES_ROUTE_FIX_CELL= AES_ROUTE_FIX_CELL_DX= AES_ROUTE_FIX_RECONNECT=open)
    reviewed=0
    if [[ "$source_stage" == route_fix && "$profile_report" != "$report" ]] &&
        reviewed_repair "$report" "$drc"; then
        mode=$reviewed_mode
        variant=$reviewed_label
        options+=("${reviewed_options[@]}")
        profile_report=$report
        reviewed=1
        status "CLOSURE_REVIEWED_REPLAY: $variant ($report)"
    elif (( index == -1 )); then
        mode=eco
        variant=default
    elif (( index < ${#strategies[@]} )); then
        strategy=${strategies[index]}
        mode=${strategy%:*}
        variant=${strategy#*:}
    else
        break
    fi
    status "CLOSURE_TRIAL: $attempt from=$source_stage drc=$drc mode=$mode variant=$variant"
    if env AES_ROUTE_CLOSE_ACTIVE=1 AES_ROUTE_FIX_SOURCE="$source_stage" AES_ROUTE_FIX_MODE="$mode" \
        AES_ROUTE_FIX_VARIANT="$variant" "${options[@]}" bash run_step.sh route_fix; then
        source_stage=route_fix
        report=$(review_path route_fix)
        improved=$(metric "$report" drc)
        if (( improved >= drc )); then
            status "CLOSURE_ERROR: candidate did not reduce DRC"
            exit 2
        fi
        status "CLOSURE_ACCEPTED: $drc -> $improved ($report)"
        drc=$improved
        index=0
    else
        code=$?
        if [[ "$code" != 3 ]]; then
            status "CLOSURE_ERROR: route_fix execution failed (exit $code)"
            exit "$code"
        fi
        status "CLOSURE_REJECTED: $mode/$variant, retained $report"
        if (( ! reviewed )); then index=$((index + 1)); fi
    fi
done

if ready "$report"; then
    status "CLOSURE_READY: $source_stage $report"
else
    status "CLOSURE_BLOCKED: $drc DRC remains in $report"
    exit 2
fi
