#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 ]]; then echo 'Use make help or bash run_layout.sh {full|reroute|resume|close_route|<one-stage>}'; exit 2; fi
case "$1" in
    full|reroute|resume)
        source ./route_status.sh
        if [[ "$1" == full ]]; then
            for stage in import floorplan power place cts; do
                bash run_step.sh "$stage"
            done
        fi
        if [[ "$1" != resume || ! -s checkpoints_nangate45/route.ckpt ]]; then
            bash run_step.sh route
        fi
        bash run_route_close.sh
        for source_stage in route_fix route; do
            if report=$(review_path "$source_stage") && ready "$report"; then break; fi
        done
        ready "$report"
        ICC_FINISH_FROM="$source_stage" bash run_step.sh finish
        ICC_CHECK_FROM=finish bash run_step.sh check
        review=$(review_path check)
        ready "$review"
        lvs="$(dirname "$review")/verify_lvs_in_design.rpt"
        if ! grep -Fqx '** Total SHORT Nets are 0.' "$lvs" || ! grep -Fqx '** Total OPEN Nets are 0.' "$lvs"; then
            echo "FLOW BLOCKED: review LVS in-design open/short nets in $lvs" >&2
            exit 2
        fi
        bash run_step.sh export
        echo 'FLOW COMPLETE: checked engineering export'
        exit 0
        ;;
    close_route)
        exec bash run_route_close.sh
        ;;
esac
if [[ "$1" == route ]]; then exec bash run_route_auto.sh; fi
if [[ "$1" == route_base ]]; then exec bash run_step.sh route; fi
exec bash run_step.sh "$1"
