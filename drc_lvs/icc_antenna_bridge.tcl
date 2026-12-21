source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]

if {![string match layout_antenna_* [file tail $LAYOUT_ROOT]]} {fatal "Use the isolated antenna layout launcher"}
lassign [route_file_text $CHECKPOINT_DIR/route_fix.ckpt] source_lib source_cell signature
if {$signature ne $INPUT_SIGNATURE || $source_cell ne "aes_top_route_fix_20261129_132430_23547"} {
    fatal "The M2 bridge was measured on a different source CEL"
}
set MW_LIB $WORK_ROOT/[file tail $LAYOUT_ROOT].mw
if {[file exists $MW_LIB]} {fatal "Antenna bridge candidate library already exists"}
create_mw_lib -technology $TECH_FILE -mw_reference_library $MW_REF -bus_naming_style {[%d]} $MW_LIB
copy_mw_cel -from_library $source_lib -from $source_cell -to_library $MW_LIB -to $source_cell
open_mw_lib $MW_LIB
open_mw_cel $source_cell
configure_rc
route_settings
define_antenna_rule $MW_LIB -mode 3 -diode_mode 1 -metal_ratio 300 -cut_ratio 0

set net_name {in_data[68]}
set net [get_flat_nets -quiet -exact $net_name]
if {[sizeof_collection $net] != 1} {fatal "No exact net $net_name"}
set points {{333.3700 687.2300} {333.3700 687.4200} {334.4750 687.4200} {334.4750 687.3700}}
foreach point [list [lindex $points 0] [lindex $points end]] {
    set found 0
    foreach_in_collection wire [get_net_shapes -quiet -of_objects $net -at $point] {
        if {[get_attribute -quiet $wire layer_name] eq "metal2"} {set found 1}
    }
    if {!$found} {
        lassign $point x y
        set region [list [list [expr {$x - 0.001}] [expr {$y - 0.001}]] \
            [list [expr {$x + 0.001}] [expr {$y + 0.001}]]]
        set vias [get_vias -quiet -of_objects $net -intersect $region]
        if {![sizeof_collection $vias]} {fatal "Bridge endpoint no longer reaches $net_name at $point"}
    }
}
# A rounded wire jog can collapse when ICC snaps it to a routing track. Use
# manufacturing-grid rectangles for the same 70 nm union and verify each bbox.
foreach rect {
    {{333.3350 687.1950} {333.4050 687.4550}}
    {{333.3350 687.3850} {334.5100 687.4550}}
    {{334.4400 687.3350} {334.5100 687.4550}}
} {
    set bridge [create_net_shape -type rect -net $net_name -layer metal2 \
        -bbox $rect -route_type signal_route_detail]
    if {[sizeof_collection $bridge] != 1} {fatal "Could not create the M2 bridge rectangle"}
    foreach drawn [concat {*}[get_attribute $bridge bbox]] expected [concat {*}$rect] {
        if {abs($drawn - $expected) > 0.0001} {fatal "ICC changed the bridge rectangle coordinates"}
    }
}
puts "ANTENNA_M2_BRIDGE $net_name $points"

set verified $REPORT_DIR/verify_bridge.rpt
verify_zrt_route -antenna false -check_from_user_shapes true > $verified
route_reports $REPORT_DIR $verified
set metrics [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $metrics
if {![route_ready $metrics] || [dict get $metrics cap] != 0} {
    save_mw_cel -as aes_antenna_bridge_review_${RUN_ID}
    fatal "Antenna bridge failed the ICC gate"
}
save_stage
exit 0
