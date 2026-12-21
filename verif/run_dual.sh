#!/usr/bin/env bash
set -euo pipefail
module load synopsys/vcs/X-2025.06
exec python3.13 "$(dirname "${BASH_SOURCE[0]}")/run_dual.py" "$@"
