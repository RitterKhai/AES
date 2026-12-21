source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]
# Replay the reviewed sizing ECO from the saved, pre-ECO Route Fix CEL.
set source_pointer "$CHECKPOINT_DIR/route_fix.ckpt"
set source_cell [lindex [route_file_text $source_pointer] 1]
if {$source_cell ne "aes_top_route_fix_20261128_155954_24352"} {
    fatal "Max-cap ECO requires the reviewed pre-ECO Route Fix CEL. Use make resume for an accepted ECO checkpoint."
}
restore_stage route_fix
route_settings

set driver_name u_decrypt/U83172
set driver [get_cells -quiet -exact $driver_name]
if {[sizeof_collection $driver] != 1 || [get_attribute $driver ref_name] ne "XNOR2_X1"} {
    fatal "Expected a single XNOR2_X1 ECO driver at $driver_name"
}
set stronger_ref $LIB_NAME/XNOR2_X2
set stronger_zn [get_lib_pins -quiet $stronger_ref/ZN]
if {[sizeof_collection $stronger_zn] != 1 || [get_attribute $stronger_zn max_capacitance] <= 26.016649} {
    fatal "XNOR2_X2 output limit does not cover the measured load"
}
set input_and_output {u_decrypt/n77537 u_decrypt/n77536 u_decrypt/n77538}
set baseline_bbox [get_attribute $driver bbox]
puts "MAXCAP_ECO_SIZE: $driver_name XNOR2_X1 -> XNOR2_X2 at $baseline_bbox"
size_cell $driver $stronger_ref
set driver [get_cells -quiet -exact $driver_name]
if {[get_attribute $driver ref_name] ne "XNOR2_X2"} {fatal "Driver replacement failed"}
legalize_placement -cells $driver -priority high
pg_connect

set verified $REPORT_DIR/verify_after_resize.rpt
verify_zrt_route > $verified
set opens [route_opens $verified]
if {$opens > 0 || [route_drc $verified] > 0} {
    set open_names {}
    foreach {line name} [regexp -all -inline -line {^net\((.+)\) has floating ports} [route_file_text $verified]] {
        lappend open_names $name
    }
    set open_names [lsort -unique $open_names]
    if {[llength $open_names] != $opens} {fatal "Cannot identify all ECO open nets"}
    set names [lsort -unique [concat $input_and_output $open_names]]
    set nets [get_flat_nets -quiet -exact $names]
    if {[sizeof_collection $nets] != [llength $names]} {fatal "Missing ECO signal net"}
    foreach_in_collection net $nets {
        if {![string equal -nocase [get_attribute $net net_type] Signal]} {
            fatal "Unexpected non-signal net in ECO scope"
        }
    }
    puts "MAXCAP_ECO_ROUTE: $names"
    route_zrt_eco -nets $nets -reroute modified_nets_only -max_detail_route_iterations 5 \
        -reuse_existing_global_route true
    set verified $REPORT_DIR/verify_after_eco.rpt
    verify_zrt_route > $verified
    if {[route_opens $verified] == 0 && [route_drc $verified] > 0} {
        lassign [concat {*}$baseline_bbox {*}[get_attribute $driver bbox]] x1 y1 x2 y2 nx1 ny1 nx2 ny2
        set lower [list [expr {min($x1,$nx1)-3.0}] [expr {min($y1,$ny1)-3.0}]]
        set upper [list [expr {max($x2,$nx2)+3.0}] [expr {max($y2,$ny2)+3.0}]]
        route_zrt_detail -incremental true -initial_drc_from_input true \
            -coordinates [list $lower $upper] -max_number_iterations 5
        set verified {}
    }
}

route_reports $REPORT_DIR $verified
set final [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $final
if {![route_ready $final]} {fatal "Drive strength ECO introduced a blocking route violation"}
if {[regexp -line {^[ \t]*u_decrypt/n77538[ \t].*\(VIOLATED\)} [route_file_text $REPORT_DIR/report_constraint.rpt]]} {
    fatal "Target signal still exceeds max-cap"
}
if {[dict get $final cap] >= 2} {fatal "Reviewed max-cap count did not improve"}
puts "MAXCAP_ECO_METRICS: $final"
save_stage
exit 0
