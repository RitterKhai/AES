#!/usr/bin/env bash
set -euo pipefail
branch=$(cd "${1:?Pass the STA layout branch}" && pwd -P)
[[ -s "$branch/checkpoints_nangate45/check.ckpt" ]]
temp_parent=${AES_STA_EXPORT_TMP_ROOT:-/dev/shm}
work=$(mktemp -d "$temp_parent/aes_sta_export.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work"
cd "$branch"
bash run_step.sh export
