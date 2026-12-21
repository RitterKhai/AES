source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]

if {![string match layout_antenna_* [file tail $LAYOUT_ROOT]]} {fatal "Use the isolated antenna layout launcher"}
lassign [route_file_text $CHECKPOINT_DIR/route_fix.ckpt] source_lib source_cell signature
if {$signature ne $INPUT_SIGNATURE} {fatal "Unexpected baseline inputs"}
if {![file isdirectory $source_lib]} {fatal "Missing baseline Milkyway library"}
set MW_LIB $WORK_ROOT/[file tail $LAYOUT_ROOT].mw
if {[file exists $MW_LIB]} {fatal "Antenna candidate library already exists"}
create_mw_lib -technology $TECH_FILE -mw_reference_library $MW_REF -bus_naming_style {[%d]} $MW_LIB
copy_mw_cel -from_library $source_lib -from $source_cell -to_library $MW_LIB -to $source_cell
open_mw_lib $MW_LIB
open_mw_cel $source_cell
configure_rc
route_settings
puts "ANTENNA_BASELINE $source_lib / $source_cell"

set fd [open $LAYOUT_ROOT/ANTENNA_TARGETS.tsv r]
gets $fd
set names {}
while {[gets $fd line] >= 0} {
    lassign [split $line \t] name first_metal
    if {$::env(AES_ANTENNA_SCOPE) eq "all" || $first_metal == 3} {lappend names $name}
}
close $fd
set nets [get_flat_nets -quiet -exact $names]
if {![llength $names] || [sizeof_collection $nets] != [llength $names]} {fatal "Invalid antenna target scope"}
set ref [get_lib_cells -quiet $LIB_NAME/ANTENNA_X1]
if {[sizeof_collection $ref] != 1} {fatal "Missing ANTENNA_X1"}
set site_width 0.19
set row_height 1.4
if {abs([get_attribute $ref area] - $site_width * $row_height) > 1e-6} {
    fatal "ANTENNA_X1 footprint differs from one Nangate45 site"
}

set placement_rows {}
set fd [open $LAYOUT_ROOT/ANTENNA_ROWS.tsv r]
gets $fd
while {[gets $fd line] >= 0} {
    lassign [split $line \t] left bottom right orientation
    dict lappend placement_rows $bottom [list $left $right $orientation]
}
close $fd

proc empty_diode_site {bbox site_width row_height rows reserved_sites} {
    upvar 1 $reserved_sites reserved
    lassign [lindex $bbox 0] left bottom
    set right [lindex $bbox 1 0]
    set best {}
    set best_distance Inf
    foreach offset {0 -1 1 -2 2 -3 3 -4 4} {
        set y [format %.4f [expr {$bottom + $offset * $row_height}]]
        if {![dict exists $rows $y]} {continue}
        for {set step 0} {$step < 48} {incr step} {
            set distance [expr {abs($offset) * $row_height + $step * $site_width}]
            if {$distance >= $best_distance} {break}
            foreach x [list [expr {$right + $step * $site_width}] [expr {$left - ($step + 1) * $site_width}]] {
                set xy [list [format %.4f $x] $y]
                if {[dict exists $reserved $xy]} {continue}
                foreach row [dict get $rows $y] {
                    lassign $row row_left row_right orientation
                    if {$x < $row_left - 1e-6 || $x + $site_width > $row_right + 1e-6} {continue}
                    set site [expr {($x - $row_left) / $site_width}]
                    if {abs($site - round($site)) > 1e-5} {continue}
                    set interior [list [list [expr {$x + 0.001}] [expr {$y + 0.001}]] \
                        [list [expr {$x + $site_width - 0.001}] [expr {$y + $row_height - 0.001}]]]
                    if {![sizeof_collection [get_cells -quiet -all -intersect $interior]]} {
                        set best [list $xy $orientation]
                        set best_distance $distance
                        break
                    }
                }
                if {$distance == $best_distance} {break}
            }
        }
    }
    if {$best ne ""} {dict set reserved [lindex $best 0] 1}
    return $best
}

# ICC's cumulative mode is a routing aid. The independent course check is the acceptance measurement.
define_antenna_rule $MW_LIB -mode 3 -diode_mode 1 -metal_ratio 300 -cut_ratio 0
verify_zrt_route -nets $nets -antenna true -drc false -open_net false -voltage_area false > $REPORT_DIR/antenna_before.rpt

set plan {}
set reserved_sites {}
set index 0
foreach_in_collection net $nets {
    set net_name [get_object_name $net]
    set owner [file dirname $net_name]
    set receivers [get_flat_pins -quiet -of_objects $net -filter {direction == in}]
    if {![sizeof_collection $receivers]} {fatal "No placed receiver on [get_object_name $net]"}
    foreach_in_collection pin $receivers {
        set receiver_name [get_object_name $pin]
        set receiver [get_cells -quiet -of_objects $pin]
        if {[sizeof_collection $receiver] != 1} {fatal "Missing receiver cell: $receiver_name"}
        set bbox [get_attribute $receiver bbox]
        if {[llength $bbox] != 2} {fatal "Missing receiver cell geometry: $receiver_name"}
        set site [empty_diode_site $bbox $site_width $row_height $placement_rows reserved_sites]
        if {$site eq ""} {fatal "No empty site near receiver: $receiver_name"}
        lassign $site xy orientation
        set name aes_antenna_diode_[incr index]
        lappend plan [list $net_name $owner $receiver_name $name $xy $orientation]
    }
}
puts "ANTENNA_PLANNED [llength $plan] diodes on [llength $names] nets"

# Resolve collections per owner before connecting, then place all new cells together.
set owners {}
foreach row $plan {
    dict lappend owners [lindex $row 1] $row
}
set placement {}
set placement_log [open $REPORT_DIR/DIODE_ENDPOINTS.tsv w]
puts $placement_log "net\treceiver\tdiode\trequested_location"
dict for {owner rows} $owners {
    if {$owner ne "."} {current_instance $owner}
    set cells {}
    set attachments {}
    foreach row $rows {
        lassign $row net_name ignored receiver_name name xy orientation
        lappend cells $name
        dict lappend attachments [file tail $net_name] $name/A
        set physical_name [expr {$owner eq "." ? $name : "$owner/$name"}]
        lappend placement [list $physical_name $xy $orientation]
        puts $placement_log "$net_name\t$receiver_name\t$physical_name\t$xy"
    }
    puts "ANTENNA_CREATE $owner [llength $cells] cells"
    create_cell $cells $ref
    set pending {}
    dict for {net_name pin_names} $attachments {
        set logical_net [get_nets -quiet -exact $net_name]
        set diode_pins [get_pins -quiet -exact $pin_names]
        if {[sizeof_collection $logical_net] != 1 || [sizeof_collection $diode_pins] != [llength $pin_names]} {
            fatal "Cannot resolve logical antenna connection $owner / $net_name"
        }
        lappend pending [list $logical_net $diode_pins]
    }
    foreach operation $pending {
        lassign $operation logical_net diode_pins
        connect_net $logical_net $diode_pins
    }
    dict for {net_name pin_names} $attachments {
        set connected [get_pins -quiet -of_objects [get_nets -quiet -exact $net_name]]
        set connected_names {}
        foreach_in_collection pin $connected {
            lappend connected_names [join [lrange [split [get_object_name $pin] /] end-1 end] /]
        }
        foreach pin $pin_names {
            if {[lsearch -exact $connected_names $pin] < 0} {fatal "Missing attachment $owner / $net_name / $pin"}
        }
    }
    if {$owner ne "."} {current_instance}
}
close $placement_log
foreach row $placement {
    lassign $row name xy orientation
    set diode [get_cells -quiet -exact $name]
    if {[sizeof_collection $diode] != 1} {fatal "Cannot resolve new diode cell $name"}
    set_cell_location -coordinates $xy -orientation $orientation -fixed $diode
}
# Re-resolve the physical net collection after the logical-to-physical rebuild.
set nets [get_flat_nets -quiet -exact $names]
if {[sizeof_collection $nets] != [llength $names]} {fatal "Invalid rebuilt antenna scope"}
pg_connect
route_zrt_eco -nets $nets -reroute modified_nets_only -reuse_existing_global_route true -max_detail_route_iterations 8
save_mw_cel -as aes_antenna_unreviewed_${RUN_ID}

proc close_eco_route {directory {fallback_regions {}}} {
    file mkdir $directory
    set detail_has_run 0
    for {set attempt 0} {$attempt <= 3} {incr attempt} {
        set verified $directory/route_repair_${attempt}.rpt
        verify_zrt_route -antenna false > $verified
        set drc [route_drc $verified]
        set opens [route_opens $verified]
        puts "ANTENNA_ROUTE_REPAIR dir=[file tail $directory] attempt=$attempt drc=$drc opens=$opens"
        if {($drc == 0 && $opens == 0) || $attempt == 3} {break}
        if {$opens > 0} {
            set open_names {}
            foreach {line name} [regexp -all -inline -line {^net\((.+)\) has floating ports} [route_file_text $verified]] {
                lappend open_names $name
            }
            set open_names [lsort -unique $open_names]
            set open_nets [get_flat_nets -quiet -exact $open_names]
            if {[llength $open_names] != $opens || [sizeof_collection $open_nets] != $opens} {
                fatal "Cannot resolve all open nets after antenna routing"
            }
            puts "ANTENNA_RECONNECT $open_names"
            route_zrt_eco -nets $open_nets -reroute modified_nets_only -reuse_existing_global_route true \
                -max_detail_route_iterations 5
        } elseif {!$detail_has_run} {
            route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations 8
            set detail_has_run 1
        } else {
            set regions {}
            foreach_in_collection marker [get_drc_errors -quiet] {
                set bbox [get_attribute -quiet $marker bbox]
                if {[llength $bbox] != 2} {continue}
                lassign [lindex $bbox 0] x1 y1
                lassign [lindex $bbox 1] x2 y2
                lappend regions [list [expr {$x1 - 2.0}] [expr {$y1 - 2.0}]] \
                    [list [expr {$x2 + 2.0}] [expr {$y2 + 2.0}]]
            }
            if {[llength $regions] == 0} {set regions $fallback_regions}
            set options {-incremental true -initial_drc_from_input true -max_number_iterations 6}
            if {[llength $regions]} {lappend options -coordinates $regions}
            route_zrt_detail {*}$options
        }
    }
    return $verified
}
set verified [close_eco_route $REPORT_DIR]
route_reports $REPORT_DIR $verified
set metrics [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $metrics
puts "ANTENNA_ECO_METRICS $metrics"
if {![route_ready $metrics]} {fatal "Antenna ECO failed the ICC routing and timing gate"}
if {$::env(AES_ANTENNA_SCOPE) eq "all" && [dict get $metrics cap] > 0} {
    file mkdir $REPORT_DIR/before_maxcap
    foreach name {REVIEW_STATUS.txt report_constraint.rpt report.qor setup_detail.rpt hold_detail.rpt} {
        file copy $REPORT_DIR/$name $REPORT_DIR/before_maxcap
    }
    set constraints [route_file_text $REPORT_DIR/report_constraint.rpt]
    set resized {}
    set sizing_regions {}
    foreach trial {
        {u_encrypt/n112645 u_encrypt/U107514 CLKBUF_X1 CLKBUF_X2 Z}
        {u_decrypt/n49059 u_decrypt/U52033 NOR3_X1 NOR3_X2 ZN}
    } {
        lassign $trial net driver old_ref new_ref output
        set pattern [format {^[ \t]*%s[ \t]+[0-9.]+[ \t]+([0-9.]+)[ \t].*\(VIOLATED\)} $net]
        if {![regexp -line -- $pattern $constraints match measured]} {continue}
        set cell [get_cells -quiet -exact $driver]
        set new_pin [get_lib_pins -quiet $LIB_NAME/$new_ref/$output]
        if {[sizeof_collection $cell] != 1 || [get_attribute $cell ref_name] ne $old_ref ||
            [sizeof_collection $new_pin] != 1 || [get_attribute $new_pin max_capacitance] <= $measured} {
            fatal "Max-cap driver or replacement differs from reviewed cell for $net"
        }
        set source_pin [get_pins -quiet -exact $driver/$output]
        if {[get_object_name [get_nets -quiet -of_objects $source_pin]] ne $net} {
            fatal "Max-cap driver pin no longer feeds $net"
        }
        lassign [get_attribute $cell bbox] lower upper
        lassign $lower x1 y1
        lassign $upper x2 y2
        lappend sizing_regions [list [expr {$x1 - 4.0}] [expr {$y1 - 4.0}]] \
            [list [expr {$x2 + 4.0}] [expr {$y2 + 4.0}]]
        puts "ANTENNA_MAXCAP_SIZE $net $driver $old_ref -> $new_ref"
        size_cell $cell $LIB_NAME/$new_ref
        lappend resized $driver
    }
    if {[llength $resized] != [dict get $metrics cap]} {fatal "Unreviewed max-cap net in antenna candidate"}
    legalize_placement -cells [get_cells -quiet -exact $resized] -priority high
    pg_connect
    set verified [close_eco_route $REPORT_DIR/maxcap $sizing_regions]
    route_reports $REPORT_DIR/maxcap $verified
    set metrics [route_metrics $REPORT_DIR/maxcap]
    route_review $REPORT_DIR/maxcap $metrics
    if {![route_ready $metrics] || [dict get $metrics cap] != 0} {
        save_mw_cel -as aes_antenna_maxcap_review_${RUN_ID}
        fatal "Max-cap repair failed the ICC gate"
    }
    foreach entry [glob -directory $REPORT_DIR/maxcap *] {
        if {[string match route_repair_* [file tail $entry]]} {continue}
        file copy -force $entry $REPORT_DIR
    }
    puts "ANTENNA_MAXCAP_METRICS $metrics"
}
set nets [get_flat_nets -quiet -exact $names]
verify_zrt_route -nets $nets -antenna true -drc false -open_net true -voltage_area false > $REPORT_DIR/antenna_after.rpt
if {[route_count $REPORT_DIR/antenna_after.rpt {^Total number of antenna violations = ([0-9]+)$}] != 0} {
    fatal "ICC still reports antenna on the selected nets"
}
puts "ANTENNA_DIODE_COUNT [llength $placement]"
save_stage
exit 0
