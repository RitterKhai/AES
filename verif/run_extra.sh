#!/usr/bin/env bash
# Suites that sit beside run.sh: primitive sweep, protocol model, mutation check.
#   ./verif/run_extra.sh primitives|protocol|mutations|all
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIF="$REPO/verif"
BUILD="${AES_BUILD_DIR:-$VERIF/build}"
MODE="${1:-all}"
VERILATOR="${VERILATOR:-verilator}"
PYTHON="${HOST_PYTHON:-python3}"
LINTOPTS="-Wall --Wno-DECLFILENAME --Wno-EOFNEWLINE --Wno-UNUSEDSIGNAL --Wno-SYNCASYNCNET --Wno-MULTIDRIVEN --Wno-TIMESCALEMOD"
rc=0

rtl_files () {
  echo "$REPO/aes_top.sv"
  ls "$REPO"/encrypt/key*/*.sv "$REPO"/decrypt/key*/*.sv | grep -v '_tb\.sv$'
}

run_primitives () {
  local out="$BUILD/primitives"
  rm -rf "$out"
  mkdir -p "$out"
  echo "####################### primitive sweep #######################"
  "$VERILATOR" --binary -j 4 --Mdir "$out" -o sim.exe --top-module tb_primitives \
    -CFLAGS -O2 "+incdir+$VERIF" $LINTOPTS \
    "$VERIF/aes_ref_pkg.sv" $(rtl_files) "$VERIF/tb_primitives.sv" > "$out/build.log" 2>&1
  if [ ! -x "$out/sim.exe" ]; then
    echo "BUILD FAILED (primitives) -- see $out/build.log"
    grep -E '%Error' "$out/build.log" | head -8
    return 1
  fi
  if ! "$out/sim.exe" > "$out/run.log" 2>&1; then
    cat "$out/run.log"
    return 1
  fi
  cat "$out/run.log"
}

run_protocol () {
  local out="$BUILD/protocol"
  rm -rf "$out"
  mkdir -p "$out"
  echo "####################### protocol model ########################"
  "$PYTHON" "$VERIF/gen_protocol_vectors.py" || return 1
  "$VERILATOR" --binary -j 4 --Mdir "$out" -o sim.exe --top-module tb_protocol \
    -CFLAGS -O2 "+incdir+$VERIF" $LINTOPTS \
    $(rtl_files) "$VERIF/tb_protocol.sv" > "$out/build.log" 2>&1
  if [ ! -x "$out/sim.exe" ]; then
    echo "BUILD FAILED (protocol) -- see $out/build.log"
    grep -E '%Error' "$out/build.log" | head -8
    return 1
  fi
  if ! "$out/sim.exe" "+VECTORS=$BUILD/vectors" +EXHAUSTIVE > "$out/run.log" 2>&1; then
    cat "$out/run.log"
    return 1
  fi
  cat "$out/run.log"
}

run_mutations () {
  echo "####################### mutation check ########################"
  "$PYTHON" "$VERIF/run_mutations.py"
}

case "$MODE" in
  primitives) run_primitives || rc=1 ;;
  protocol)   run_protocol || rc=1 ;;
  mutations)  run_mutations || rc=1 ;;
  all)
    run_primitives || rc=1
    run_protocol || rc=1
    run_mutations || rc=1
    ;;
  *) echo "usage: $0 primitives|protocol|mutations|all" >&2; exit 2 ;;
esac
exit "$rc"
