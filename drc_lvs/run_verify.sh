#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
project=$(cd .. && pwd -P)
release="$project/layout/final_result"
export ICC_SHELL=${ICC_SHELL:-"$HOME/Tools/L-2016.03-SP1/bin/icc_shell"}
command -v "$ICC_SHELL" >/dev/null
command -v python >/dev/null
source "$project/layout/route_status.sh"

mkdir -p "$root/runs"
run_dir=$(mktemp -d "$root/runs/verify_XXXXXXXX")
printf 'Verification run %s\n' "$run_dir"
exec 3>&1 > "$run_dir/run.log" 2>&1
published=0
trap 'rc=$?; echo "VERIFY_EXIT=$rc"; if [[ $published == 1 ]]; then cp "$run_dir/run.log" "$root/final/run.log"; fi; echo "VERIFY_EXIT=$rc" >&3' EXIT

read -r mw_lib stream signature < "$release/checkpoints_nangate45/export.ckpt"
read -r check_lib check_cell check_signature < "$release/checkpoints_nangate45/check.ckpt"
[[ $mw_lib == "$check_lib" && $signature == "$check_signature" ]]
[[ $stream =~ ^aes_top_g_[0-9]{8}_[0-9]{6}_[0-9]+$ && -d $mw_lib ]]
run_id=${stream#aes_top_g_}
bundle="$release/outputs_nangate45/$run_id"
manifest="$bundle/EXPORT_INFO.txt"
grep -Fx 'Logical top: aes_top' "$manifest"
grep -Fx "Run ID: $run_id" "$manifest"
grep -Fx "Streamed CEL: $stream" "$manifest"
grep -Fx "Checked source CEL: $check_cell" "$manifest"
for ext in v sdc def sdf spef gds; do
    file="aes_top_layout.$ext"
    expected=$(awk -v f="$file" '$1==f && $3=="bytes" && $4=="SHA-256" && NF==5 {print $5}' "$manifest")
    [[ $expected =~ ^[a-f0-9]{64}$ ]]
    (cd "$bundle"; printf '%s  %s\n' "$expected" "$file" | sha256sum -c -)
done
cp "$manifest" "$run_dir/EXPORT_INFO.txt"
cp "$release/checkpoints_nangate45/"{export,check}.ckpt "$run_dir/"
mkdir "$run_dir/scripts"
cp "$root/"{run_verify.sh,verify_icc.tcl,prepare_calibre.py,review_lvs.py} "$run_dir/scripts/"
python "$root/prepare_calibre.py" "$project" "$bundle" aes_top "$stream" "$run_dir/calibre_inputs"
if [[ -f "$root/vm_icc_inventory.log" ]]; then cp "$root/vm_icc_inventory.log" "$run_dir/"; fi

native="$HOME/aes_icc_build_nangate45"
exec 9>"$native/aes_layout.lock"
flock -n 9
if ! pgrep -x lmgrd >/dev/null; then
    echo 'Starting the existing lab license with loadLic'
    bash -ic 'loadLic' > "$run_dir/loadLic.log" 2>&1 </dev/null &
    for ((attempt=0; attempt<20; attempt++)); do
        if pgrep -x lmgrd >/dev/null; then break; fi
        sleep 1
    done
    pgrep -x lmgrd >/dev/null
fi

export AES_PROJECT="$project" AES_VERIFY_DIR="$run_dir" AES_VERIFY_LIB="$mw_lib" AES_VERIFY_CELL="$stream"
export AES_VERIFY_SIGNATURE="$signature"
export AES_ROUTE_CORES=${AES_ROUTE_CORES:-4}
native_run=$(mktemp -d "$native/drc_lvs_XXXXXXXX")
(cd "$native_run"; "$ICC_SHELL" -f "$root/verify_icc.tcl") > "$run_dir/icc.log" 2>&1
grep -Fq "VERIFY_RESTORED: $mw_lib / $stream" "$run_dir/icc.log"
grep -q '^ICC_VERIFY_COMPLETE:' "$run_dir/icc.log"
if grep -Eq '^[[:space:]]*(Error:|Fatal:|VERIFY ERROR:)' "$run_dir/icc.log"; then exit 2; fi
ready "$run_dir/REVIEW_STATUS.txt"
test "$(metric "$run_dir/REVIEW_STATUS.txt" cap)" = 0
python "$root/review_lvs.py" "$run_dir/verify_lvs_in_design.rpt" "$bundle/aes_top_layout.v" > "$run_dir/LVS_REVIEW.txt"

{
    printf 'Layout export: %s\n' "$run_id"
    printf 'Milkyway stream CEL: %s\n' "$stream"
    printf 'ICC routing DRC: PASS\nICC in-design LVS connectivity: PASS\n'
    printf 'GDSII Calibre DRC: NOT RUN\nGDSII Calibre LVS: NOT RUN\n'
    printf 'The prepared Calibre runsets are in calibre_inputs/. This run verifies the Milkyway stream CEL.\n'
} | tee "$run_dir/RESULT.txt"

staging=$(mktemp -d "$root/.final_XXXXXXXX")
cp -a "$run_dir"/. "$staging/"
if [[ -e "$root/final" ]]; then
    previous="$root/runs/previous_final_$(basename "$run_dir")"
    mv -T -- "$root/final" "$previous"
    if ! mv -T -- "$staging" "$root/final"; then
        mv -T -- "$previous" "$root/final"
        exit 2
    fi
else
    mv -T -- "$staging" "$root/final"
fi
published=1
echo 'VERIFY_COMPLETE: final'
