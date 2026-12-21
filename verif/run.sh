#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# AES regression runner.
#
#   ./verif/run.sh [--vcd] [sv|cpp|tables|all] [NRAND]
#
#     sv      SystemVerilog self-checking testbenches (encrypt|decrypt/key*/aes_*_tb.sv)
#     cpp     C++/Verilator harness in verif/cpp (independent second opinion)
#     tables  exhaustive sbox / inv_sbox / rcon table sweep in every directory
#     all     all of the above (default)
#
#     --vcd   also dump a waveform per variant, into $AES_VCD_DIR (default
#             verif/build/vcd) as <tag>_sv.vcd and <tag>_cpp.vcd. Equivalent to
#             AES_VCD=1. Applies to the sv and cpp harnesses; the tables sweep
#             has no clock, so it is skipped. Because dumping a 15-stage
#             pipeline carrying full key bundles costs tens of MB per thousand
#             vectors, --vcd lowers the default NRAND to 20 -- pass an explicit
#             count to override.
#
#   NRAND is the number of random vectors per variant (default 2000, or 20 under
#   --vcd).
#
# Every build elaborates the aes_top wrapper together with ALL six variant
# directories. Each directory's leaf modules carry that variant's prefix
# (enc128_single_round, dec256_key_expansion, ...) so nothing collides, and
# building them together keeps that property continuously under test.
#
# For the SystemVerilog builds this is not merely tidy, it is REQUIRED: the
# whitebox path dut.g_core.u_core resolves against the LAST arm of aes_top's
# case-generate (all arms share the block name g_core), so aes_decrypt_256 must
# be on the command line even when building an encrypt testbench. The C++ builds
# have no such reference and would be happy with just the selected core, since
# Verilator does not resolve module references inside an untaken generate branch.
#
# Environment overrides:
#   VERILATOR      path to the verilator binary
#   CXX            host compiler for the C++ reference self-check (default g++)
#   AES_BUILD_DIR  scratch directory for generated code (default verif/build)
#   AES_VCD        set to 1 for the same effect as --vcd
#   AES_VCD_DIR    where waveforms land (default $AES_BUILD_DIR/vcd)
# ---------------------------------------------------------------------------
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIF="$REPO/verif"
BUILD="${AES_BUILD_DIR:-$VERIF/build}"

# Flags may appear anywhere; positional arguments keep their order and meaning.
VCD="${AES_VCD:-0}"
POS=()
for arg in "$@"; do
  case "$arg" in
    --vcd)     VCD=1 ;;
    --no-vcd)  VCD=0 ;;
    -h|--help) sed -n '3,30p' "${BASH_SOURCE[0]}" | sed 's/^# \?//'; exit 0 ;;
    -*)        echo "unknown option: $arg" >&2; exit 2 ;;
    *)         POS+=("$arg") ;;
  esac
done
set -- ${POS[@]+"${POS[@]}"}

MODE="${1:-all}"
# Precedence: explicit argument, then the NRAND env var, then a default that
# depends on whether we are dumping waveforms (see --vcd in the header).
if   [ -n "${1:-}" ] && [ -n "${2:-}" ]; then NRAND="$2"
elif [ -n "${NRAND:-}" ];                then NRAND="$NRAND"
elif [ "$VCD" = 1 ];                     then NRAND=20
else                                          NRAND=2000
fi
VCD_DIR="${AES_VCD_DIR:-$BUILD/vcd}"
VERILATOR="${VERILATOR:-$(command -v verilator || true)}"
CXX="${CXX:-g++}"

if [ -z "$VERILATOR" ]; then
  echo "error: verilator not found. Install it, or set VERILATOR=/path/to/verilator." >&2
  exit 127
fi

# Under MSYS/Cygwin, arguments embedded in a flag (+incdir+..., -I...) are not
# path-translated automatically, so a native verilator.exe never sees them.
winpath () {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}
VERIF_W="$(winpath "$VERIF")"

# Some gcc builds (seen with MSYS2 ucrt64 gcc 16.1.0) fail to link std::string's
# move constructor at -Os, which is what Verilator's --binary uses by default.
# Forcing -O2 sidesteps it and costs nothing.
CFLAGS_OPT="-O2"

# The designs are warning-free under -Wall with only these five waived, so no
# --Wno-fatal: any new lint warning fails the build and therefore the regression.
#   DECLFILENAME  several modules do not match their file name by design
#   EOFNEWLINE    pre-existing whitespace style
#   UNUSEDSIGNAL  low words of the last key-expansion chunk are correctly discarded
#   SYNCASYNCNET  testbench-only: tb_common.svh reads rst_n synchronously to gate
#                 checks, while the DUT (by design) uses it as an async reset --
#                 a real and unavoidable pattern given the chosen reset style, not
#                 a hazard. Never fires on the RTL itself, only the SV testbenches.
#   MULTIDRIVEN   testbench-only: tb_common.svh's shadow_* arrays are written by
#                 two different processes (push_xact_raw writes index 0 only; the
#                 checker always block shifts indices 1..NR only) -- provably
#                 disjoint indices, but Verilator's driver-conflict check doesn't
#                 disambiguate at the array-index level. Never fires on the RTL.
LINTOPTS="-Wall --Wno-DECLFILENAME --Wno-EOFNEWLINE --Wno-UNUSEDSIGNAL --Wno-SYNCASYNCNET --Wno-MULTIDRIVEN"

# Waveform build options, empty unless --vcd. --trace-max-array has to clear the
# largest array worth looking at -- rk_pipe is NR*(NR+1), up to 210 words -- as
# Verilator SILENTLY omits anything above the limit, and its default of 32 would
# drop exactly the signals you opened a waveform to inspect. --trace-structs
# keeps the keybundle_t names readable rather than flattened.
TRACEOPTS=""
if [ "$VCD" = 1 ]; then
  TRACEOPTS="--trace-vcd --trace-max-array 1024 --trace-structs"
fi

# The tag doubles as the module-name prefix every leaf module in that directory
# carries (enc128_sbox, dec256_inv_mix_columns, ...), which is what lets all six
# variants be elaborated together despite implementing the same round functions.
#
# The top module is always aes_top now; MODE/KEY_BITS are derived from the tag.
#
# tag  dir              cpp-define  tb-module
VARIANTS=(
  "enc128 encrypt/key128 VAR_ENC128 aes_encrypt_128_tb"
  "enc192 encrypt/key192 VAR_ENC192 aes_encrypt_192_tb"
  "enc256 encrypt/key256 VAR_ENC256 aes_encrypt_256_tb"
  "dec128 decrypt/key128 VAR_DEC128 aes_decrypt_128_tb"
  "dec192 decrypt/key192 VAR_DEC192 aes_decrypt_192_tb"
  "dec256 decrypt/key256 VAR_DEC256 aes_decrypt_256_tb"
)

rc=0

# --- the wrapper plus every variant's design sources, testbenches excluded ---
rtl_files () { echo "$REPO/aes_top.sv"; ls "$REPO"/encrypt/key*/*.sv "$REPO"/decrypt/key*/*.sv | grep -v '_tb\.sv$'; }

# --- aes_top parameters for a variant tag (enc128 -> ENCRYPT, 128) -----------
# Quotes have to survive all the way to verilator for a string parameter, hence
# the embedded \" -- a bare -GMODE=ENCRYPT is parsed as a decimal constant.
mode_of () { case "${1%???}" in enc) echo ENCRYPT ;; dec) echo DECRYPT ;; esac; }
keybits_of () { echo "${1#???}"; }

# --- report a written waveform, or complain loudly if it never appeared -------
vcd_report () {
  if [ -s "$1" ]; then
    echo "  vcd: $1 ($(du -h "$1" | cut -f1))"
  else
    echo "  vcd: MISSING -- expected $1"; rc=1
  fi
}

# --- SystemVerilog self-checking testbenches --------------------------------
run_sv () {
  echo "##################### SystemVerilog testbenches #####################"
  for v in "${VARIANTS[@]}"; do
    set -- $v; local tag=$1 dir=$2 tb=$4
    local out="$BUILD/sv_$tag"
    rm -rf "$out"; mkdir -p "$out"
    # +define+AES_VCD arms the $dumpfile/$dumpvars block in tb_common.svh; the
    # path is handed over at run time via +VCD=, through cygpath because sim.exe
    # is a native binary that cannot open an MSYS-style path.
    local vcddef="" simvcd=""
    if [ "$VCD" = 1 ]; then
      mkdir -p "$VCD_DIR"
      vcddef="+define+AES_VCD"
      simvcd="+VCD=$(winpath "$VCD_DIR/${tag}_sv.vcd")"
    fi
    "$VERILATOR" --binary -j 4 --Mdir "$out" -o sim.exe --top-module "$tb" \
      -CFLAGS "$CFLAGS_OPT" "+incdir+$VERIF_W" $LINTOPTS $TRACEOPTS $vcddef \
      "$VERIF/aes_ref_pkg.sv" $(rtl_files) "$REPO/$dir"/*_tb.sv > "$out/build.log" 2>&1
    if [ ! -x "$out/sim.exe" ]; then
      echo "BUILD FAILED ($tag) -- see $out/build.log"
      grep -E '^%Error' "$out/build.log" | head -5
      rc=1; continue
    fi
    local w
    w=$(grep -oE '%Warning-[A-Z]+' "$out/build.log" | sort | uniq -c | tr -s ' \n' ' ')
    [ -n "$w" ] && echo "  lint:${w}"
    # Deliberately NOT `"$out/sim.exe" ... | grep -v '^- ' || rc=1`. A pipeline's
    # exit status is the LAST command's, and this script does not set pipefail, so
    # grep succeeding (it always does -- the sim prints plenty) would mask a
    # failing simulator: every whitebox mismatch would be swallowed and the run
    # would still report PASS with exit 0. Capture the status first, filter after.
    if ! "$out/sim.exe" "+NRAND=$NRAND" ${simvcd:+"$simvcd"} > "$out/run.log" 2>&1; then rc=1; fi
    grep -v '^- ' "$out/run.log"
    [ "$VCD" = 1 ] && vcd_report "$VCD_DIR/${tag}_sv.vcd"
  done
}

# --- C++ harness (independent second opinion) -------------------------------
run_cpp () {
  echo "###################### C++/Verilator harness ########################"
  printf "reference model self-check ... "
  if "$CXX" -O2 -std=c++17 -I"$VERIF/cpp" -o "$BUILD/selfcheck.exe" "$VERIF/cpp/selfcheck.cpp" 2>/dev/null \
     && "$BUILD/selfcheck.exe" > "$BUILD/selfcheck.log" 2>&1; then
    tail -1 "$BUILD/selfcheck.log"
  else
    echo "FAILED -- see $BUILD/selfcheck.log"; rc=1; return
  fi
  for v in "${VARIANTS[@]}"; do
    set -- $v; local tag=$1 def=$3
    local out="$BUILD/cpp_$tag"
    rm -rf "$out"; mkdir -p "$out"
    # --trace-vcd defines VM_TRACE, which is what compiles the tracing in
    # verif/cpp/tb.cpp; the output path is argv[2], cygpath'd as above.
    local cppvcd=""
    if [ "$VCD" = 1 ]; then
      mkdir -p "$VCD_DIR"
      cppvcd="$(winpath "$VCD_DIR/${tag}_cpp.vcd")"
    fi
    "$VERILATOR" --cc --exe --build -j 4 --Mdir "$out" -o sim.exe --top-module aes_top \
      "-GMODE=\"$(mode_of "$tag")\"" "-GKEY_BITS=$(keybits_of "$tag")" \
      -CFLAGS "$CFLAGS_OPT -I$VERIF_W/cpp -D$def" $LINTOPTS $TRACEOPTS \
      $(rtl_files) "$VERIF/cpp/tb.cpp" > "$out/build.log" 2>&1
    if [ ! -x "$out/sim.exe" ]; then
      echo "BUILD FAILED ($tag) -- see $out/build.log"
      grep -E '^%Error' "$out/build.log" | head -5
      rc=1; continue
    fi
    if ! "$out/sim.exe" "$NRAND" ${cppvcd:+"$cppvcd"} > "$out/run.log" 2>&1; then rc=1; fi
    cat "$out/run.log"
    [ "$VCD" = 1 ] && vcd_report "$VCD_DIR/${tag}_cpp.vcd"
  done
}

# --- exhaustive primitive-table sweep ---------------------------------------
run_tables () {
  echo "################## exhaustive sbox / rcon sweep #####################"
  [ "$VCD" = 1 ] && echo "  (no waveform: these primitives are purely combinational, there is no clock)"
  for v in "${VARIANTS[@]}"; do
    set -- $v; local tag=$1 dir=$2
    echo "===== $dir ====="
    for prim in sbox inv_sbox rcon; do
      local f="$REPO/$dir/$prim.sv"
      [ -f "$f" ] || continue
      local def
      case $prim in
        sbox)     def=TBL_SBOX ;;
        inv_sbox) def=TBL_INVSBOX ;;
        rcon)     def=TBL_RCON ;;
      esac
      local out="$BUILD/tbl_${tag}_$prim"
      rm -rf "$out"; mkdir -p "$out"
      "$VERILATOR" --cc --exe --build -j 4 --Mdir "$out" -o t.exe --top-module "${tag}_$prim" \
        -CFLAGS "$CFLAGS_OPT -I$VERIF_W/cpp -D$def -DTBL_HDR='\"V${tag}_$prim.h\"' -DTBL_CLASS=V${tag}_$prim" $LINTOPTS \
        "$f" "$VERIF/cpp/tb_tables.cpp" > "$out/build.log" 2>&1
      if [ -x "$out/t.exe" ]; then
        if ! "$out/t.exe" > "$out/run.log" 2>&1; then rc=1; fi
        cat "$out/run.log"
      else echo "  BUILD FAILED ($prim) -- see $out/build.log"; rc=1; fi
    done
  done
}

mkdir -p "$BUILD"
echo "verilator : $("$VERILATOR" --version 2>&1 | head -1)"
echo "random vectors per variant : $NRAND"
[ "$VCD" = 1 ] && echo "waveforms : $VCD_DIR"
echo

case "$MODE" in
  sv)     run_sv ;;
  cpp)    run_cpp ;;
  tables) run_tables ;;
  all)    run_sv; echo; run_cpp; echo; run_tables ;;
  *)      echo "usage: $0 [sv|cpp|tables|all] [NRAND]" >&2; exit 2 ;;
esac

echo
echo "####################################################################"
if [ $rc -eq 0 ]; then echo "PASS -- no mismatches"; else echo "FAIL -- see output above"; fi
exit $rc
