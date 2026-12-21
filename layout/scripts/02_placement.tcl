source [file join [file dirname [info script]] common.tcl]
restore_stage power
set_pnet_options -partial [list $PG_V_LAYER $PG_H_LAYER]
# No scan DEF or SAIF in this AES project. Do not request DFT optimization.
connect_tie_cells -max_wirelength 200 -tie_high_lib_cell LOGIC1_X1 -tie_low_lib_cell LOGIC0_X1 -max_fanout 5 -obj_type cell_inst -objects [get_cells -hier *]
check_physical_design -stage pre_place_opt > $REPORT_DIR/pre_place_opt.rpt
# Default to congestion-driven placement after non-converging route repair.
# Set AES_PLACE_CONGESTION=0 only to reproduce the original baseline.
set place_congestion 1
if {[info exists ::env(AES_PLACE_CONGESTION)]} {
    set place_congestion $::env(AES_PLACE_CONGESTION)
}
if {$place_congestion ne "0" && $place_congestion ne "1"} {
    fatal "AES_PLACE_CONGESTION must be 0 or 1"
}
if {[info exists ::env(AES_PLACE_MAX_UTIL)] && $::env(AES_PLACE_MAX_UTIL) ne ""} {
    set max_util $::env(AES_PLACE_MAX_UTIL)
    if {![string is double -strict $max_util] || !($max_util > 0 && $max_util <= 1)} {
        fatal "AES_PLACE_MAX_UTIL must be greater than 0 and at most 1"
    }
    if {[set_congestion_options -max_util $max_util] == 0} {
        fatal "Cannot apply placement congestion utilization limit"
    }
    puts "PLACEMENT CONGESTION MAX UTIL: $max_util"
}
if {$place_congestion eq "1"} {
    puts "PLACEMENT MODE: congestion-driven"
    place_opt -congestion
} else {
    puts "PLACEMENT MODE: baseline"
    place_opt
}
pg_connect
check_legality > $REPORT_DIR/check_legality.rpt
# Recheck physical PG connectivity after placement optimization.
verify_pg_nets > $REPORT_DIR/verify_pg_nets.rpt
source [file join [file dirname [info script]] route_review.tcl]
if {[route_pg_errors $REPORT_DIR/verify_pg_nets.rpt] != 0} {fatal "PG verification failed; review report"}
design_report
timing_reports
save_stage
exit 0
