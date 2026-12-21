#!/usr/bin/env bash
set -euo pipefail

if (( $# > 2 )); then
    echo "Usage: bash STA/run_sta.sh [layout_export_directory] [Nangate45_library.db]" >&2
    exit 2
fi

script_dir=$(cd "$(dirname "$0")" && pwd -P)
project_dir=$(dirname "$script_dir")
default_release="$project_dir/drc_lvs/final/antenna_eco/icc/outputs_nangate45/20261129_141727_25408"
default_lib="$project_dir/layout/lib/icc_lab/logical_lib/NangateOpenCellLibrary_typical.db"
release=$(cd "${1:-$default_release}" && pwd -P)
library=$(readlink -f "${2:-$default_lib}")
pt_shell=$(command -v "${PT_SHELL:-pt_shell}") || {
    echo 'pt_shell is unavailable. Load the configured PrimeTime environment first.' >&2
    exit 2
}
if [[ ! -s "$library" ]]; then
    echo "Missing Nangate45 .db library: $library" >&2
    exit 2
fi

manifest="$release/EXPORT_INFO.txt"
run_id=$(awk '$1=="Run" && $2=="ID:" {print $3}' "$manifest")
top=$(awk '$1=="Logical" && $2=="top:" {print $3}' "$manifest")
if [[ ! "$run_id" =~ ^[0-9]{8}_[0-9]{6}_[0-9]+$ || "$top" != aes_top ]]; then
    echo "Invalid AES layout export manifest: $manifest" >&2
    exit 2
fi

runs_dir=${AES_STA_RUNS_DIR:-"$script_dir/runs"}
mkdir -p "$runs_dir"
runs_dir=$(cd "$runs_dir" && pwd -P)
run_dir=$(mktemp -d "$runs_dir/pt_${run_id}_XXXXXX")
printf 'STA_RUN_DIR=%s\n' "$run_dir"
sta_spef="$run_dir/aes_top_sta.spef"
trap 'rc=$?; rm -f -- "$sta_spef"; if (( rc != 0 )); then printf "FAILED (%s)\n" "$rc" > "$run_dir/STATUS.txt"; fi' EXIT

cp "$manifest" "$run_dir/LAYOUT_EXPORT_INFO.txt"
(
    cd "$release"
    for file in aes_top_layout.v aes_top_layout.sdc aes_top_layout.spef; do
        if [[ ! -s "$file" ]]; then
            echo "Missing release input: $file" >&2
            exit 2
        fi
        expected=$(awk -v file="$file" '$1==file && $4=="SHA-256" {print $5}' "$manifest")
        if [[ ! "$expected" =~ ^[[:xdigit:]]{64}$ ]]; then
            echo "Missing SHA-256 in manifest for $file" >&2
            exit 2
        fi
        printf '%s  %s\n' "$expected" "$file" | sha256sum -c -
        printf '%s  %s\n' "$expected" "$file" >> "$run_dir/INPUTS.sha256"
    done
)
sha256sum "$library" >> "$run_dir/INPUTS.sha256"
cp "$script_dir/check_sta.tcl" "$script_dir/"*.awk "$script_dir/run_sta.sh" "$run_dir/"

export AES_STA_RELEASE="$release" AES_STA_LIBRARY="$library" AES_STA_TOP="$top"
export AES_STA_SPEF="$sta_spef"
export AES_STA_RELEASE_ID="$run_id"
awk -v info="$run_dir/SDC_PREPARATION.txt" -f "$script_dir/prepare_sdc.awk" \
    "$release/aes_top_layout.sdc" > "$run_dir/aes_top_sta.sdc"
awk -v mapping_file="$run_dir/SPEF_NAME_MAP.tsv" -f "$script_dir/prepare_spef.awk" \
    "$release/aes_top_layout.sdc" "$release/aes_top_layout.spef" > "$sta_spef"

cd "$run_dir"
printf 'layout_export=%s\ntop=%s\nlibrary=%s\npt_shell=%s\n' \
    "$run_id" "$top" "$library" "$pt_shell" > RUN_INFO.txt
sha256sum aes_top_sta.sdc aes_top_sta.spef > PREPARED_INPUTS.sha256
if ! "$pt_shell" -f check_sta.tcl > primetime.log 2>&1; then
    tail -60 primetime.log >&2
    exit 1
fi
if ! grep -qx 'AES_STA_REPORTS_COMPLETE' primetime.log || grep -qE '^[[:space:]]*(Error|Fatal):' primetime.log; then
    echo "PrimeTime did not complete cleanly; see $run_dir/primetime.log" >&2
    grep -m 12 -E '^[[:space:]]*(Error|Fatal):' primetime.log >&2 || true
    exit 1
fi
if grep -lE '^[[:space:]]*(Error|Fatal):' ./*.rpt >&2 ||
   ! grep -qE '^[[:space:]]*0 error\(s\)' parasitics_command.log; then
    echo "Report generation or SPEF import error in $run_dir" >&2
    exit 1
fi
awk -f "$script_dir/summarize_sta.awk" report_annotated_parasitics.rpt report_global_timing.rpt > STA_SUMMARY.txt
grep -E '^AES_STA_WORST_(SETUP|HOLD)_SLACK_NS=' primetime.log >> STA_SUMMARY.txt
awk '
    $1 == "setup" || $1 == "hold" {
        gsub(/\([[:space:]]*[0-9]+%\)/, "", $0)
        if (NF != 5) { invalid = 1; next }
        print $1 "_violated_checks=" $4
        print $1 "_untested_checks=" $5
        rows++
    }
    END { if (invalid || rows != 2) exit 2 }
' report_analysis_coverage.rpt >> STA_SUMMARY.txt
awk '
    NF == 1 && $1 ~ /^[a-z][a-z_]+$/ { section = $1 }
    $NF == "(VIOLATED)" && (section == "max_capacitance" || section == "max_transition") {
        violations[section]++
    }
    END {
        print "max_capacitance_violations=" violations["max_capacitance"] + 0
        print "max_transition_violations=" violations["max_transition"] + 0
    }
' report_constraint.rpt >> STA_SUMMARY.txt
sed -n 's/^timing_status=//p' STA_SUMMARY.txt > STATUS.txt
cat STA_SUMMARY.txt
