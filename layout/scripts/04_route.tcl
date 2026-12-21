source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]
restore_stage cts
# Use only licensed cores allocated to this VM (default: 4).
set route_cores 4
if {[info exists ::env(AES_ROUTE_CORES)]} {
    set route_cores $::env(AES_ROUTE_CORES)
}
if {![string is integer -strict $route_cores] || $route_cores < 1} {
    fatal "Invalid AES_ROUTE_CORES"
}
set_host_options -max_cores $route_cores
set_propagated_clock [all_clocks]
set_pnet_options -partial [list $PG_V_LAYER $PG_H_LAYER]
# Defer optional redundant-via conversion until base routing is clean.
set_route_zrt_common_options \
    -post_detail_route_redundant_via_insertion off \
    -concurrent_redundant_via_mode off
route_zrt_group -all_clock_nets
# Preserve intermediate Milkyway snapshots for diagnosis/recovery.
route_zrt_auto -max_detail_route_iterations 40 \
    -save_after_global_route true \
    -save_after_track_assignment true \
    -save_after_detail_route true \
    -save_cell_prefix aes_route_${RUN_ID}
verify_zrt_route > $REPORT_DIR/verify_initial_route.rpt
save_mw_cel -as aes_route_initial_${RUN_ID}
# Timing-aware optimization after initial route, then incremental DRC repair.
# Re-enable hold fixing after CTS and initial routing.
set_fix_hold [all_clocks]
route_opt -incremental
# Generate fresh DRC input before a bounded incremental repair.
verify_zrt_route > $REPORT_DIR/verify_before_repair.rpt
if {[route_drc $REPORT_DIR/verify_before_repair.rpt] > 0} {
    route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations 10
}
pg_connect
# Produce the same review metrics as the existing route_fix stage.
route_reports $REPORT_DIR
set baseline [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $baseline
# Retain the legacy report names, now with six-digit precision.
file copy -force $REPORT_DIR/setup_detail.rpt $REPORT_DIR/report.timing_setup
file copy -force $REPORT_DIR/hold_detail.rpt $REPORT_DIR/report.timing_hold
puts "ROUTE_BASELINE: $baseline"
save_stage
exit 0
