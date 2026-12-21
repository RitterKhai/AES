#!/usr/bin/env bash
# ICC Classic: preserve the baseline before starting a separate bounded fix.
set -euo pipefail
cd "$(dirname "$0")"
C=checkpoints_nangate45
AUTO=${AES_AUTO_ROUTE_FIX:-1}
LIMIT=${AES_AUTO_FIX_MAX_DRC:-500}
case "$AUTO" in 0|1) ;; *) echo 'AES_AUTO_ROUTE_FIX must be 0 or 1' >&2; exit 2;; esac
[[ "$LIMIT" =~ ^(0|[1-9][0-9]{0,8})$ ]] || { echo 'Invalid AES_AUTO_FIX_MAX_DRC' >&2; exit 2; }
# Do not silently run with missing dependencies from the earlier patch.
for f in scripts/route_review.tcl scripts/04c_route_fix.tcl run_step.sh route_status.sh; do
    [[ -s "$f" ]] || { echo "Missing $f; reinstall complete Util50 package" >&2; exit 2; }
done
source ./route_status.sh
# A new base run invalidates/archives previous downstream pointers via run_step.sh.
bash run_step.sh route
base=$(review_path route)
for k in drc opens setup hold cap transition pg legality; do
    metric "$base" "$k" >/dev/null
done
summary="$(dirname "$base")/AUTO_ROUTE_FIX_STATUS.txt"
# Record a readable result even when the optional repair cannot run.
report() { printf '%s\n' "$@" | tee "$summary"; }
if ready "$base"; then
    report 'BASELINE_READY: automatic repair skipped.' "Baseline: $base" 'Review max capacitance separately; not signoff.' 'Next (after review): make finish ICC_FINISH_FROM=route'
    exit 0
fi
if [[ "$AUTO" == 0 ]]; then
    report 'AUTO_FIX_DISABLED: baseline retained; not ready for finish.' "Baseline: $base"
    exit 0
fi
for k in opens pg legality; do
    if [[ $(metric "$base" "$k") != 0 ]]; then
        report "AUTO_FIX_SKIPPED: baseline $k violations require manual review." "Baseline: $base" 'Do not finish.'
        exit 0
    fi
done
if (( $(metric "$base" drc) > LIMIT )); then
    report "AUTO_FIX_SKIPPED: DRC exceeds trial threshold $LIMIT; investigate congestion." "Baseline: $base" 'Do not finish.'
    exit 0
fi
# Separate ICC invocation: route.ckpt has already been committed.
report 'AUTO_FIX_RUNNING: one bounded route_fix trial.' "Baseline: $base"
if ! AES_ROUTE_FIX_SOURCE=route AES_ROUTE_FIX_MODE="${AES_AUTO_FIX_MODE:-detail}" bash run_step.sh route_fix; then
    report 'AUTO_FIX_EXECUTION_FAILED: baseline route.ckpt remains intact.' "Baseline: $base" 'Review the route_fix log; do not finish.'
    exit 2
fi
fix=$(review_path route_fix)
for k in drc opens setup hold cap transition pg legality; do
    metric "$fix" "$k" >/dev/null
done
if ready "$fix"; then
    report 'CANDIDATE_READY: route_fix checkpoint is recommended after review.' "Baseline: $base" "Candidate: $fix" 'Review max capacitance separately; not signoff.' 'Next (after review): make finish ICC_FINISH_FROM=route_fix'
else
    # A dirty candidate is not eligible for finish. Prefer baseline unless all
    # blocking violation counts are non-increasing and physical DRC decreases.
    better=0; worse=0
    for k in drc opens setup hold transition pg legality; do
        b=$(metric "$base" "$k"); f=$(metric "$fix" "$k")
        if [[ "$k" == drc ]] && (( f < b )); then better=1; fi
        if (( f > b )); then worse=1; fi
    done
    if (( better && ! worse )); then
        decision='CANDIDATE_IMPROVED_BUT_NOT_READY: retain both checkpoints; review route_fix.'
    else
        decision='CANDIDATE_NOT_ACCEPTED: retain baseline route.ckpt; candidate remains for diagnosis.'
    fi
    report "$decision" "Baseline: $base" "Candidate: $fix" 'Do not finish; review congestion/DRC and timing before another run.'
fi
