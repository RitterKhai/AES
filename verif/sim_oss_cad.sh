#!/usr/bin/env bash
# Simulation flow for the six aes_top cores, driven by oss-cad-suite Verilator.
#
#   ./verif/sim_oss_cad.sh [sv|cpp|tables|primitives|protocol|mutations|all] [NRAND]
#
# Default is the SystemVerilog self-check (directed KATs, FIPS pins, corners,
# walking bits, and NRAND random blocks with distinct in-flight keys).
# When the simulator exits, record_checklist.py rewrites TESTPLAN.md and fills
# TEST_CHECKLIST.md / TEST_CHECKLIST.html from the logs under verif/build.
# oss-cad-suite is located from OSS_CAD_SUITE, then from the sibling of this
# repo under ~/Downloads.
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-sv}"
NRAND="${2:-64}"

if [ -n "${OSS_CAD_SUITE:-}" ]; then
  SUITE="$OSS_CAD_SUITE"
elif [ -x "$HOME/Downloads/oss-cad-suite/bin/verilator" ]; then
  SUITE="$HOME/Downloads/oss-cad-suite"
else
  echo "error: oss-cad-suite not found. Set OSS_CAD_SUITE to the extracted suite." >&2
  exit 127
fi

# The suite's environment replaces python. Keep the host interpreter for the
# checklist recorder; the suite copy is not needed and has been killed mid-run.
HOST_PYTHON="$(command -v python3)"

# shellcheck disable=SC1091
source "$SUITE/environment"
export VERILATOR="${VERILATOR:-$SUITE/bin/verilator}"

echo "oss-cad-suite : $SUITE"
echo "verilator     : $("$VERILATOR" --version 2>&1 | head -1)"
echo "mode          : $MODE"
echo "nrand         : $NRAND"
echo

set +e
rc=0
case "$MODE" in
  sv|cpp|tables|all)
    export HOST_PYTHON
    bash "$REPO/verif/run.sh" "$MODE" "$NRAND" || rc=$?
    ;;
  primitives|protocol|mutations) ;;
  *)
    echo "usage: $0 [sv|cpp|tables|primitives|protocol|mutations|all] [NRAND]" >&2
    exit 2
    ;;
esac
if [ "$MODE" = all ] || [ "$MODE" = primitives ] || [ "$MODE" = protocol ] || [ "$MODE" = mutations ]; then
  extra="$MODE"
  [ "$MODE" = all ] && extra=all
  VERILATOR="$VERILATOR" HOST_PYTHON="$HOST_PYTHON" bash "$REPO/verif/run_extra.sh" "$extra" || rc=$?
fi
"$HOST_PYTHON" "$REPO/verif/record_checklist.py"
rec=$?
if [ "$rc" -eq 0 ]; then
  rc=$rec
fi
exit "$rc"
