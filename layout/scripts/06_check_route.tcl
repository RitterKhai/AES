source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]
# Explicitly select finished or routed snapshot; no implicit fallback.
set prev $::env(ICC_CHECK_FROM)
restore_stage $prev
set_propagated_clock [all_clocks]
extract_rc
route_reports $REPORT_DIR
set metrics [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $metrics
if {![route_ready $metrics]} {fatal "Check stage has blocking route/timing/PG violations; no check checkpoint published"}
verify_lvs -check_open_locator -check_short_locator > $REPORT_DIR/verify_lvs_in_design.rpt
check_legality > $REPORT_DIR/check_legality.rpt
report_clock_tree -summary > $REPORT_DIR/report_clock_tree.rpt
report_clock -skew > $REPORT_DIR/report_clock_skew.rpt
design_report
file copy -force $REPORT_DIR/setup_detail.rpt $REPORT_DIR/report.timing_setup
file copy -force $REPORT_DIR/hold_detail.rpt $REPORT_DIR/report.timing_hold
set f [open $REPORT_DIR/SIGNOFF_LIMITATIONS.txt w]; puts $f "ICC in-design checks only. Review opens/shorts/DRC and timing manually. No ICV deck supplied; no independent GDS LVS, DRC, EM/IR, MCMM or formal equivalence signoff."; close $f
save_stage
exit 0
