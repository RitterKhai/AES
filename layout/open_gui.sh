#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
stage=${1:-floorplan}
case "$stage" in import|floorplan|power|place|cts|route|route_fix|finish|check|export) ;; *) echo 'Invalid stage'; exit 2;; esac
[[ -s checkpoints_nangate45/$stage.ckpt ]] || { echo "Missing $stage checkpoint"; exit 2; }
export ICC_GUI_STAGE=$stage ICC_STEP=gui ICC_RUN_ID="$(date +%Y%m%d_%H%M%S)_$$"
script="$PWD/scripts/open_gui.tcl"
mkdir -p "$HOME/aes_icc_build_nangate45"
exec 9>"$HOME/aes_icc_build_nangate45/aes_layout.lock"
flock -n 9 || { echo 'Another ICC session holds the layout lock'; exit 2; }
cd "$HOME/aes_icc_build_nangate45"
"${ICC_SHELL:-icc_shell}" -gui -f "$script"
