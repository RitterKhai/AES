#!/usr/bin/env bash
# Deterministic preflight of the chosen kit, not a global PDK search.
set -euo pipefail
cd "$(dirname "$0")"
pdk=${NANGATE_PDK:-$HOME/PDK_Nangate45/icc_lab}
synth=../synth/outputs_nangate45
check_hash() { [[ -s "$1" ]] && [[ $(sha256sum -- "$1" | awk '{print $1}') == "$2" ]] || { echo "FAIL hash or missing: $1" >&2; exit 2; }; echo "OK SHA256: $1"; }
check_hash "$pdk/logical_lib/NangateOpenCellLibrary_typical.db" 36218b28bf4146770df4eec400c3466da74ade6999af1252703fc8902768c606
check_hash "$synth/aes_top_synth.netlist.v" 91f3dafdbd8eef4721d01fc3491b8ae927b4543ac38421d25a96a987d205f8b7
check_hash "$synth/aes_top_synth.sdc" e34d3750d419414d2bda538c8ed432f0e3ca4c3c24c959336a1644b72dce345a
[[ $(cat "$synth/synthesis.done") == NANGATE45_SYNTHESIS_COMPLETED_REVIEW_REPORTS ]] || { echo 'FAIL synthesis marker' >&2; exit 2; }
for p in tech/NangateOpenCellLibrary.tf tech/macro.map tluplus/NangateOpenCellLibrary.tluplus tluplus/NangateOpenCellLibrary.map; do
    [[ -s "$pdk/$p" ]] || { echo "FAIL missing: $pdk/$p" >&2; exit 2; }; echo "OK $p"
done
n=0
while IFS= read -r cell; do
    [[ -n "$cell" ]] || continue
    for view in CEL FRAM; do
        compgen -G "$pdk/physical_lib/NangateOpenCellLibrary/$view/$cell:*" >/dev/null || { echo "FAIL missing $view $cell" >&2; exit 2; }
    done
    n=$((n+1))
done < scripts/expected_cells.txt
[[ $n == 63 ]] || { echo "FAIL cell count: $n"; exit 2; }
echo "OK: $n/63 mapped cell types have CEL and FRAM views."
for cell in LOGIC0_X1 LOGIC1_X1 CLKBUF_X1 CLKBUF_X2 CLKBUF_X3 BUF_X4 BUF_X8 BUF_X16 BUF_X32 FILLCELL_X32 FILLCELL_X16 FILLCELL_X8 FILLCELL_X4 FILLCELL_X2 FILLCELL_X1; do
    for view in CEL FRAM; do compgen -G "$pdk/physical_lib/NangateOpenCellLibrary/$view/$cell:*" >/dev/null || { echo "FAIL missing $view $cell"; exit 2; }; done
done
echo 'OK: tie, CTS and filler physical views.'
command -v "${ICC_SHELL:-icc_shell}" || { echo 'ICC executable not on PATH; load tool before make import.'; exit 2; }
echo 'Preflight PASS (filesystem only).'
