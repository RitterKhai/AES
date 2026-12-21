#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
step=${1:-}
C=checkpoints_nangate45
source ./route_status.sh
case "$step" in
 import) script=00_import; prev=''; downstream='floorplan power place cts route route_fix finish check export';;
 floorplan) script=01_floorplan; prev=import; downstream='power place cts route route_fix finish check export';;
 power) script=01b_powerplan; prev=floorplan; downstream='place cts route route_fix finish check export';;
 place) script=02_placement; prev=power; downstream='cts route route_fix finish check export';;
 cts) script=03_cts; prev=place; downstream='route route_fix finish check export';;
 route) script=04_route; prev=cts; downstream='route_fix finish check export';;
 route_fix) script=04c_route_fix; prev=route; downstream='finish check export';
   if [[ ${AES_ROUTE_FIX_MODE:-} == maxcap_size ]]; then
       script=04d_maxcap_eco; prev=route_fix
   fi;;

 finish) script=04b_finish; prev=${ICC_FINISH_FROM:-}; downstream='check export';
   if [[ -z "$prev" ]]; then
       # Never prefer a failed candidate just because its checkpoint exists.
       for s in route route_fix; do
           if r=$(review_path "$s") && ready "$r"; then prev=$s; break; fi
       done
       if [[ -z "$prev" ]]; then echo 'No ready route checkpoint. Review route reports before finish.' >&2; exit 2; fi
   fi
   case "$prev" in route|route_fix) ;; *) echo 'ICC_FINISH_FROM must be route or route_fix' >&2; exit 2;; esac
   export ICC_FINISH_FROM=$prev;;
 check) script=06_check_route; prev=${ICC_CHECK_FROM:-finish}; downstream='export';
   case "$prev" in route|route_fix|finish) ;; *) echo 'ICC_CHECK_FROM must be route, route_fix or finish' >&2; exit 2;; esac
   export ICC_CHECK_FROM=$prev;;
 export) script=05_export; prev=check; downstream='';;
 *) echo 'Usage: bash run_step.sh {import|floorplan|power|place|cts|route|route_fix|finish|check|export}' >&2; exit 2;;
esac
icc=${ICC_SHELL:-icc_shell}
command -v "$icc" >/dev/null || { echo 'ERROR: load ICC classic or set ICC_SHELL to its executable.' >&2; exit 2; }
mkdir -p logs_nangate45 "$C" reports_nangate45 outputs_nangate45 "$HOME/aes_icc_build_nangate45"
command -v flock >/dev/null || { echo 'ERROR: flock required' >&2; exit 2; }
exec 9>"$HOME/aes_icc_build_nangate45/aes_layout.lock"
flock -n 9 || { echo 'ERROR: Another layout process is running on this VM.' >&2; exit 2; }
if [[ -n "$prev" && ! -s "$C/$prev.ckpt" ]]; then echo "ERROR: Missing $prev checkpoint; run make $prev first." >&2; exit 2; fi
export ICC_STEP=$step ICC_RUN_ID="$(date +%Y%m%d_%H%M%S)_$$"
log="logs_nangate45/${script}_${ICC_RUN_ID}.log"
marker="$C/$step.$ICC_RUN_ID.tmp"
echo "Nangate45 | Step: $step | Run: $ICC_RUN_ID"
echo 'Stage completion records the generated checkpoint. Review its signoff scope and reports separately.'
# Run ICC from native Linux: all tool scratch files stay off HGFS.
work="$HOME/aes_icc_build_nangate45/run_$ICC_RUN_ID"
mkdir -p "$work"
script_path="$PWD/scripts/$script.tcl"
log_path="$PWD/$log"
if ! (cd "$work"; "$icc" -f "$script_path") 2>&1 | tee "$log_path"; then
    status="reports_nangate45/$step/$ICC_RUN_ID/ROUTE_FIX_V3_STATUS.txt"
    if [[ ${AES_ROUTE_CLOSE_ACTIVE:-0} == 1 && "$step" == route_fix && ! -e "$marker" && -s "$status" ]] &&
        grep -Eq '^status = (REJECTED_KEEP_PREVIOUS_CHECKPOINT|NO_CHANGE_CHECKPOINT_RETAINED)$' "$status" &&
        ! grep -Eq '^[[:space:]]*(Error:|Fatal:|LAYOUT ERROR:)' "$log"; then
        echo "CANDIDATE RETAINED FOR REVIEW: $status"
        exit 3
    fi
    echo "FAILED: $step (see $log)" >&2; exit 2
fi
if [[ ! -s "$marker" ]] || grep -Eq '^[[:space:]]*(Error:|Fatal:|LAYOUT ERROR:)' "$log"; then
    # Some ZRoute child diagnostics are redirected to the verification report.
    grep -nE 'DCSH-1|ZRT-414' "reports_nangate45/$step/$ICC_RUN_ID/"*.rpt 2>/dev/null || :
    echo "FAILED or incomplete: $step (see $log)" >&2; exit 2
fi
# Commit pointer only on success; keep all previous CELs and archived pointers.
for s in $step $downstream; do
    if [[ -f "$C/$s.ckpt" ]]; then mv "$C/$s.ckpt" "$C/$s.archived.$ICC_RUN_ID"; fi
done
mv "$marker" "$C/$step.ckpt"
echo "COMPLETE: $step; review $log and reports_nangate45/$step/$ICC_RUN_ID/"
