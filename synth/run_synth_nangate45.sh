#!/usr/bin/env bash
# Use AES_SYNTH_ISOLATE=1 to keep this run in its own result directory.
set -euo pipefail
SYNTH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$SYNTH_DIR/dc_command_nangate45.src"
LIB="$SYNTH_DIR/../layout/lib/icc_lab/logical_lib/NangateOpenCellLibrary_typical.db"
if ! command -v dc_shell >/dev/null 2>&1; then
    export PATH="$HOME/MyPrograms/synopsys/L-2016.03-SP1/bin:$PATH"
fi
command -v dc_shell >/dev/null 2>&1 || { echo 'ERROR: load Design Compiler (dc_shell) first.' >&2; exit 1; }
[[ -r "$SCRIPT" && -s "$LIB" ]] || { echo "ERROR: Missing Tcl script or Nangate45 .db: $LIB" >&2; exit 1; }
RUN_ID="$(date +%Y%m%d_%H%M%S)_$$"
NATIVE="$HOME/aes_dc_build_nangate45/$RUN_ID"
# Prevent simultaneous runs from overwriting the same outputs. On interrupted runs,
# remove this lock manually only after checking there is no active synthesis.
LOCK="$SYNTH_DIR/.nangate45_synth.lock"
mkdir "$LOCK" 2>/dev/null || { echo "ERROR: Run lock exists: $LOCK" >&2; exit 1; }
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT
RESULT_ROOT="$SYNTH_DIR"
if [[ ${AES_SYNTH_ISOLATE:-0} == 1 ]]; then
    RESULT_ROOT="${AES_SYNTH_RUNS_DIR:-$SYNTH_DIR/runs_nangate45}/$RUN_ID"
else
    ARCHIVE="$SYNTH_DIR/archive_nangate45/$RUN_ID"
    for name in reports_nangate45 outputs_nangate45; do
        if [[ -d "$SYNTH_DIR/$name" ]]; then
            mkdir -p "$ARCHIVE"
            mv "$SYNTH_DIR/$name" "$ARCHIVE/$name"
        fi
    done
fi
mkdir -p "$NATIVE" "$RESULT_ROOT/logs_nangate45"
RESULT_ROOT=$(cd "$RESULT_ROOT" && pwd -P)
export NANGATE_RESULTS_ROOT="$RESULT_ROOT"
export NANGATE_WORK_DIR="$NATIVE/work"
LOG="$RESULT_ROOT/logs_nangate45/dc_aes_nangate45_${RUN_ID}.log"
cd "$NATIVE"
echo "DC: $(command -v dc_shell)"
echo "Nangate45 DB: $LIB"
echo "SYNTH_RUN=$RESULT_ROOT"
echo "Log: $LOG"
set +e
dc_shell -f "$SCRIPT" 2>&1 | tee "$LOG"
status=("${PIPESTATUS[@]}")
set -e
if [[ ${status[0]} -ne 0 || ${status[1]} -ne 0 || ! -s "$RESULT_ROOT/outputs_nangate45/synthesis.done" ]]; then
    echo "ERROR: Synthesis did not complete successfully. Inspect $LOG" >&2
    exit 1
fi
echo "Synthesis completed. Review setup/hold/design checks before Layout."
echo "Outputs: $RESULT_ROOT/outputs_nangate45"
echo "Reports: $RESULT_ROOT/reports_nangate45"
