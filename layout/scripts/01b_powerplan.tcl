source [file join [file dirname [info script]] common.tcl]
restore_stage floorplan
source $LAYOUT_ROOT/power_plan.tcl
redirect -file $REPORT_DIR/check_physical_constraints.rpt {
    set physical_rc [check_physical_constraints]
    puts "check_physical_constraints return: $physical_rc"
}
if {$physical_rc eq "0"} {fatal "check_physical_constraints returned 0"}
set f [open $REPORT_DIR/check_physical_constraints.rpt r]
set report_text [read $f]
close $f
if {[regexp -nocase {Missing (Power|Ground) nets in the floorplan} $report_text]} {
    fatal "Physical PG network missing; inspect check_physical_constraints.rpt"
}
# Do not equate successful execution with zero connectivity violations.
redirect -file $REPORT_DIR/verify_pg_nets.rpt {
    set pg_verify_result [verify_pg_nets]
    puts "verify_pg_nets return: $pg_verify_result"
}
source [file join [file dirname [info script]] route_review.tcl]
if {[route_pg_errors $REPORT_DIR/verify_pg_nets.rpt] != 0} {fatal "PG verification failed; review power report"}
report_area > $REPORT_DIR/report.area
set f [open $REPORT_DIR/PG_REVIEW_REQUIRED.txt w]
puts $f "Review verify_pg_nets.rpt for floating/disconnected PG pins, opens and shorts before make place. PNS virtual sources are not package pads or EM/IR signoff. Recheck PG after placement/CTS/finishing."
close $f
save_stage
exit 0
