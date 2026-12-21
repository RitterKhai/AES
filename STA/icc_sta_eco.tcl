source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]

proc one {collection description} {
    if {[sizeof_collection $collection] != 1} {fatal "Expected exactly one $description"}
    return $collection
}

proc signal_nets_of {objects} {
    set names {}
    foreach_in_collection net [get_flat_nets -quiet -of_objects $objects] {
        if {![string equal -nocase [get_attribute $net net_type] Signal]} {
            fatal "Unexpected non-signal net in timing ECO scope"
        }
        lappend names [get_object_name $net]
    }
    return $names
}

proc eco_cell_width {ref} {
    set area [get_attribute [one [get_lib_cells -quiet $ref] $ref] area]
    set sites [expr {round($area / (0.19 * 1.4))}]
    if {$sites < 1 || abs($area - $sites * 0.19 * 1.4) > 1e-6} {
        fatal "Unexpected Nangate45 row footprint for $ref"
    }
    return [expr {$sites * 0.19}]
}

proc nearest_vacant_site {anchor width rows} {
    lassign [lindex $anchor 0] left bottom
    set right [lindex $anchor 1 0]
    set best {}
    set best_distance Inf
    foreach offset {0 -1 1 -2 2 -3 3 -4 4 -5 5} {
        set y [format %.4f [expr {$bottom + $offset * 1.4}]]
        if {![dict exists $rows $y]} {continue}
        for {set step 0} {$step < 80} {incr step} {
            set distance [expr {abs($offset) * 1.4 + $step * 0.19}]
            if {$distance >= $best_distance} {break}
            foreach x [list [expr {$right + $step * 0.19}] [expr {$left - $width - $step * 0.19}]] {
                foreach row [dict get $rows $y] {
                    lassign $row row_left row_right orientation
                    if {$x < $row_left - 1e-6 || $x + $width > $row_right + 1e-6} {continue}
                    set site [expr {($x - $row_left) / 0.19}]
                    if {abs($site - round($site)) > 1e-5} {continue}
                    set interior [list [list [expr {$x + 0.001}] [expr {$y + 0.001}]] \
                        [list [expr {$x + $width - 0.001}] [expr {$y + 1.399}]]]
                    if {[sizeof_collection [get_cells -quiet -all -intersect $interior]] != 0} {continue}
                    set best [list [list [format %.4f $x] $y] $orientation]
                    set best_distance $distance
                    break
                }
                if {$distance == $best_distance} {break}
            }
        }
    }
    if {$best eq ""} {fatal "No empty ECO site near $anchor"}
    return $best
}

lassign [route_file_text $LAYOUT_ROOT/SOURCE_ROUTE.ckpt] source_lib source_cell source_signature
if {$source_cell ne "aes_top_route_fix_20261129_140905_25060" ||
    [lrange $source_signature 0 1] ne [lrange $INPUT_SIGNATURE 0 1] ||
    [llength $source_signature] != [llength $INPUT_SIGNATURE]} {
    fatal "Wrong final antenna Route Fix checkpoint"
}
foreach old [lrange $source_signature 2 end] live [lrange $INPUT_SIGNATURE 2 end] {
    if {[file tail [lindex $old 0]] ne [file tail [lindex $live 0]] ||
        [lindex $old 1] ne [lindex $live 1]} {
        fatal "Input bytes changed since the approved checkpoint: $live"
    }
}
set MW_LIB $WORK_ROOT/[file tail $LAYOUT_ROOT].mw
if {[file exists $MW_LIB]} {fatal "Timing ECO candidate library already exists"}
create_mw_lib -technology $TECH_FILE -mw_reference_library $MW_REF -bus_naming_style {[%d]} $MW_LIB
copy_mw_cel -from_library $source_lib -from $source_cell -to_library $MW_LIB -to $source_cell
open_mw_lib $MW_LIB
open_mw_cel $source_cell
configure_rc
route_settings

route_reports $REPORT_DIR/before
set before [route_metrics $REPORT_DIR/before]
route_review $REPORT_DIR/before $before
if {![route_ready $before]} {fatal "The source candidate is no longer route clean"}
puts "PT_ECO_BASELINE: $source_cell $before"

set rows {}
foreach line [lrange [split [string trim [route_file_text $LAYOUT_ROOT/PLACEMENT_ROWS.tsv]] "\n"] 1 end] {
    lassign [split [string trim $line] \t] left bottom right orientation
    dict lappend rows $bottom [list $left $right $orientation]
}
set buffer_width [eco_cell_width $LIB_NAME/BUF_X1]
set resized_name u_decrypt/U16447
set resized [one [get_cells -quiet -exact $resized_name] $resized_name]
if {[get_attribute $resized ref_name] ne "XOR2_X1"} {fatal "Unexpected max-cap driver"}
set output_pin [one [get_lib_pins -quiet $LIB_NAME/XOR2_X2/Z] "XOR2_X2/Z library pin"]
if {[get_attribute $output_pin max_capacitance] <= 25.329735} {
    fatal "XOR2_X2 output limit does not cover the verified PrimeTime load"
}
set names [signal_nets_of [get_pins -of_objects $resized]]
lassign [nearest_vacant_site [get_attribute $resized bbox] [eco_cell_width $LIB_NAME/XOR2_X2] $rows] xy orientation
size_cell $resized $LIB_NAME/XOR2_X2
set resized [one [get_cells -quiet -exact $resized_name] "$resized_name after resizing"]
if {[get_attribute $resized ref_name] ne "XOR2_X2"} {fatal "Max-cap driver resize failed"}
set_cell_location -coordinates $xy -orientation $orientation -fixed $resized
puts "PT_ECO_RESIZE $resized_name XOR2_X1 XOR2_X2 at $xy $orientation"

set i 0
foreach endpoint [split [string trim [route_file_text $LAYOUT_ROOT/HOLD_ENDPOINTS.txt]] "\n"] {
    set pin [one [get_pins -quiet -exact $endpoint] $endpoint]
    set receiver [one [get_cells -quiet -of_objects $pin] "$endpoint receiver"]
    set old_net [signal_nets_of $pin]
    if {[llength $old_net] != 1} {fatal "Unknown hold endpoint net: $endpoint"}
    lappend names {*}$old_net
    incr i
    set buffer_name [format "AES_PT_HOLD_BUF_%03d" $i]
    set net_name [format "AES_PT_HOLD_NET_%03d" $i]
    lassign [nearest_vacant_site [get_attribute $receiver bbox] $buffer_width $rows] xy orientation
    insert_buffer -new_cell_names $buffer_name -new_net_names $net_name \
        -location $xy -orientation $orientation $pin $LIB_NAME/BUF_X1
    set buffer [one [get_cells -quiet -hierarchical "${buffer_name}*"] $buffer_name]
    if {[get_attribute $buffer ref_name] ne "BUF_X1"} {fatal "Unexpected hold buffer type"}
    set_cell_location -coordinates $xy -orientation $orientation -fixed $buffer
    lappend names {*}[signal_nets_of [get_pins -of_objects $buffer]]
    puts "PT_ECO_HOLD $endpoint $old_net [get_object_name $buffer] at $xy $orientation"
}
if {$i != 28} {fatal "Wrong number of hold endpoints"}

pg_connect
legalize_placement -check_only > $REPORT_DIR/placement_before_route.rpt
set names [lsort -unique $names]
set nets [get_flat_nets -quiet -exact $names]
if {[sizeof_collection $nets] != [llength $names]} {fatal "Could not resolve all timing ECO nets"}
puts "PT_ECO_ROUTE [llength $names] signal nets"
save_mw_cel -as aes_top_sta_eco_placed
remove_route_by_type -nets $nets -signal_detail_route -signal_global_route -keep_frozen_net
route_zrt_eco -nets $nets -reroute modified_nets_first_then_others \
    -max_detail_route_iterations 15 -utilize_dangling_wires false

set verify $REPORT_DIR/verify_after_eco.rpt
verify_zrt_route > $verify
if {[route_drc $verify] > 50} {
    fatal "Excess DRC after targeted ECO routing. Keep the baseline."
}
if {[route_opens $verify] > 0 || [route_drc $verify] > 0} {
    route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations 5
    set verify {}
}
route_reports $REPORT_DIR $verify
set after [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $after
puts "PT_ECO_LOCAL_REVIEW $after"
if {![route_ready $after] || [dict get $after cap] != 0} {
    save_mw_cel -as ${TOP_NAME}_sta_eco_review_${RUN_ID}
    fatal "Timing ECO candidate did not pass the ICC gate"
}
save_stage
exit 0
