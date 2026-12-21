source [file join [file dirname [info script]] common.tcl]
restore_stage place
set_pnet_options -partial [list $PG_V_LAYER $PG_H_LAYER]
foreach ref $CTS_REFS {if {[sizeof_collection [get_lib_cells -quiet $LIB_NAME/$ref]] != 1} {fatal "Missing CTS reference $ref"}}
set_clock_tree_references -references $CTS_REFS
check_clock_tree > $REPORT_DIR/check_clock_tree_pre.rpt
check_physical_design -stage pre_clock_opt > $REPORT_DIR/pre_clock_opt.rpt
set_fix_hold [all_clocks]
# Keep the proven CTS command unchanged to isolate the utilization experiment.
# Congestion removal is not enabled in this CTS command.
clock_opt -fix_hold_all_clocks -no_clock_route
pg_connect
set_propagated_clock [all_clocks]
report_clock_tree -summary > $REPORT_DIR/report_clock_tree.rpt
report_clock -skew > $REPORT_DIR/report_clock_skew.rpt
check_legality > $REPORT_DIR/check_legality.rpt
verify_pg_nets > $REPORT_DIR/verify_pg_nets.rpt
source [file join [file dirname [info script]] route_review.tcl]
if {[route_pg_errors $REPORT_DIR/verify_pg_nets.rpt] != 0} {fatal "PG verification failed; review report"}
timing_reports
file copy -force $REPORT_DIR/report.timing_setup $REPORT_DIR/setup_detail.rpt
file copy -force $REPORT_DIR/report.timing_hold $REPORT_DIR/hold_detail.rpt
report_constraint -all_violators > $REPORT_DIR/report_constraint.rpt
save_stage
exit 0
