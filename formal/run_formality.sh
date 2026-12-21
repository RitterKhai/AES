#!/usr/bin/env bash
set -euo pipefail
if (( $# < 1 || $# > 2 )); then
    echo 'Usage: bash formal/run_formality.sh SYNTHESIS_RUN [LAYOUT_EXPORT]' >&2
    exit 2
fi

formal=$(cd "$(dirname "$0")" && pwd -P)
project=$(dirname "$formal")
synth=$(cd "$1/outputs_nangate45" && pwd -P)
fm_shell=$(command -v "${FM_SHELL:-fm_shell}") || {
    echo 'ERROR: Load Synopsys Formality (fm_shell) first.' >&2
    exit 2
}
grep -Fqx NANGATE45_SYNTHESIS_COMPLETED_REVIEW_REPORTS "$synth/synthesis.done"

phase=synth
implementation="$synth/aes_top_synth.netlist.v"
if (( $# == 2 )); then
    layout=$(cd "$2" && pwd -P)
    manifest="$layout/EXPORT_INFO.txt"
    implementation="$layout/aes_top_layout.v"
    phase=layout
    grep -Fqx 'Logical top: aes_top' "$manifest"
    expected=$(awk '$1=="aes_top_layout.v" && $4=="SHA-256" {print $5}' "$manifest")
    [[ $expected =~ ^[[:xdigit:]]{64}$ ]]
    printf '%s  %s\n' "$expected" "$implementation" | sha256sum -c -
fi

runs=${AES_FORMAL_RUNS_DIR:-"$formal/runs"}
mkdir -p "$runs"
runs=$(cd "$runs" && pwd -P)
run=$(mktemp -d "$runs/fm_${phase}_$(date +%Y%m%d_%H%M%S)_XXXXXXXX")
trap 'rc=$?; printf "%s\n" "$rc" > "$run/EXIT"' EXIT
printf 'FORMALITY_RUN=%s\n' "$run"
cp "$formal/"run_formality.{sh,tcl} "$formal/rtl_files.tcl" "$run/"
printf 'phase=%s\nsynthesis=%s\nimplementation=%s\n' "$phase" "$synth" "$implementation" > "$run/RUN_INFO.txt"
if (( $# == 2 )); then
    cp "$manifest" "$run/LAYOUT_EXPORT_INFO.txt"
    cp "$formal/project_logic_netlist.awk" "$run/"
    cdl="$project/drc_lvs/freepdk45_inputs/NangateOpenCellLibrary.cdl"
    # The pinned physical reference advertises one signal input and two supplies.
    printf '%s  %s\n' 457f0e3836b369f56d2cb04aab2a16d0e40b56d32bf2c62f19475b0abca2f6b3 "$cdl" | sha256sum -c -
    awk '$1==".SUBCKT" && $2=="ANTENNA_X1" {
             if (NF!=5 || $3!="A" || $4!="VDD" || $5!="VSS") exit 2
             if (getline<=0 || NF!=4 || $1!="*.PININFO" || $2!="A:I" || $3!="VDD:P" || $4!="VSS:G") exit 2
             found=1
         }
         END { if(!found) exit 2 }' "$cdl"
    original="$implementation"
    implementation="$run/aes_top_formality_logic.v"
    awk -v expected=469 -v audit="$run/ANTENNA_INPUT_LOADS.tsv" \
        -f "$formal/project_logic_netlist.awk" "$original" > "$implementation"
    sha256sum "$original" "$cdl" "$implementation" > "$run/LOGIC_PROJECTION.sha256"
fi

export AES_FORMAL_ROOT="$project" AES_FORMAL_RESULT="$run" AES_FORMAL_IMPL="$implementation"
export AES_FORMAL_SVF="$synth/aes_top_synth.svf"
export AES_FORMAL_DB="$project/layout/lib/icc_lab/logical_lib/NangateOpenCellLibrary_typical.db"
cd "$run"
"$fm_shell" -f run_formality.tcl </dev/null > formality.log 2>&1 || { tail -45 formality.log >&2; exit 2; }
grep -Fx 'FORMALITY RESULT: PASS / EQUIVALENT' formality.log
grep -Fq "No 'black boxes' matched" reports/report.black_boxes.rpt
grep -Eq '^[[:space:]]*0\(0\) Unmatched reference\(implementation\) compare points' formality.log
sha256sum -c formality.pass
