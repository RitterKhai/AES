# AES / ICC classic L-2016.03-SP1 / Nangate45 -- Route Fix V3
# Default: ECO from the current best route_fix.ckpt. Never fall back silently.
# AES_ROUTE_FIX_MODE: eco (default), opt_eco, detail, region, local_place, targeted,
# ripup, clip, diagnose, or an automatic strategy from run_route_close.sh.
# AES_ROUTE_FIX_SOURCE=route is explicit bootstrap for a freshly routed design.
source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]
source [file join [file dirname [info script]] route_auto_repair.tcl]

proc rf3_env {key default} {
    if {[info exists ::env($key)]} {return $::env($key)}
    return $default
}
proc rf3_validate {metrics} {
    array set m $metrics
    foreach k {drc opens setup hold cap transition pg legality} {
        if {![info exists m($k)] || ![string is integer -strict $m($k)] || $m($k)<0} {
            fatal "Invalid Route Fix V3 metric: $k"
        }
    }
}
proc rf3_accept {before candidate} {
    array set b $before
    array set c $candidate
    if {$c(drc) >= $b(drc)} {return 0}
    foreach k {opens setup hold transition pg legality} {
        if {$c($k) > $b($k)} {return 0}
    }
    # Max capacitance is report-only for this coursework, not a signoff waiver.
    return 1
}
proc rf3_status {status before candidate} {
    global REPORT_DIR source_stage mode
    set f [open $REPORT_DIR/ROUTE_FIX_V3_STATUS.txt w]
    puts $f "status = $status"
    puts $f "source_stage = $source_stage"
    puts $f "mode = $mode"
    puts $f "before = $before"
    puts $f "candidate = $candidate"
    puts $f "max_capacitance_policy = REPORT_ONLY_NOT_SIGNOFF"
    close $f
    puts "ROUTE_FIX_V3_STATUS: $status"
    puts "ROUTE_FIX_V3_BEFORE: $before"
    puts "ROUTE_FIX_V3_CANDIDATE: $candidate"
}
# Record physical layers and resolved net names, which survive the ICC session.
proc rf3_markers {dir} {
    set f [open $dir/DRC_MARKERS.txt w]
    puts $f "ICC DRC objects from latest verify_zrt_route (not signoff)"
    if {[llength [info commands get_drc_errors]] == 0} {
        puts $f "DRC query command unavailable; use verify_zrt_route report and GUI."
        close $f
        return
    }
    set errs [get_drc_errors -quiet]
    puts $f "marker_count = [sizeof_collection $errs]"
    set i 0
    foreach_in_collection e $errs {
        incr i
        puts $f "marker $i:"
        foreach a {type bbox layer_names net1_name net2_name route_types shapes} {
            puts $f "  $a = [get_attribute -quiet $e $a]"
        }
        set net_names {}
        set net_types {}
        foreach_in_collection n [get_attribute -quiet $e nets] {
            lappend net_names [get_object_name $n]
            lappend net_types [get_attribute -quiet $n net_type]
        }
        puts $f "  nets = $net_names"
        puts $f "  net_types = $net_types"
    }
    close $f
}
proc rf3_iterations {default} {
    set iterations [rf3_env AES_ROUTE_FIX_ITERATIONS $default]
    if {![string is integer -strict $iterations] || $iterations < 1 || $iterations > 10} {
        fatal "AES_ROUTE_FIX_ITERATIONS must be an integer from 1 to 10"
    }
    return $iterations
}
proc rf3_region {} {
    set box [rf3_env AES_ROUTE_FIX_BOX {}]
    if {[catch {llength $box} length] || $length != 2} {
        fatal {Set AES_ROUTE_FIX_BOX to {llx lly} {urx ury}}
    }
    foreach point $box {
        if {[llength $point] != 2} {fatal "Each region corner must contain two coordinates"}
        foreach coordinate $point {
            if {![regexp {^[+-]?[0-9]+(\.[0-9]+)?$} $coordinate]} {
                fatal "Invalid region coordinate: $coordinate"
            }
        }
    }
    lassign [lindex $box 0] llx lly
    lassign [lindex $box 1] urx ury
    if {$llx >= $urx || $lly >= $ury} {fatal "Region corners are reversed or coincide"}
    return $box
}
proc rf3_clip_drc_routes {names {reverse 0}} {
    set wires {}
    set vias {}
    set clipped_nets {}
    foreach_in_collection marker [get_drc_errors -quiet] {
        set box [get_attribute -quiet $marker bbox]
        set layers [get_object_name [get_attribute -quiet $marker layers]]
        if {$box eq "" || $layers eq ""} {continue}
        set marker_nets [get_attribute -quiet $marker nets]
        set count [sizeof_collection $marker_nets]
        for {set i 0} {$i < $count} {incr i} {
            set index [expr {$reverse ? $count - 1 - $i : $i}]
            set net [index_collection $marker_nets $index]
            set name [get_object_name $net]
            set route_mode [get_attribute -quiet $net route_mode]
            if {[lsearch -exact $names $name] < 0 || [string match -nocase *frozen* $route_mode]} {
                continue
            }
            set cut_wires {}
            foreach_in_collection wire [get_net_shapes -quiet -of_objects $net -intersect $box] {
                set type [string tolower [get_attribute -quiet $wire route_type]]
                set layer [get_attribute -quiet $wire layer_name]
                if {$type in {"signal route" signal_route} && $layer in $layers} {
                    set cut_wires [add_to_collection $cut_wires $wire]
                }
            }
            set cut_vias {}
            foreach_in_collection via [get_vias -quiet -of_objects $net -intersect $box] {
                set type [string tolower [get_attribute -quiet $via route_type]]
                if {$type ni {"signal route" signal_route}} {continue}
                foreach attr {via_layer lower_layer upper_layer} {
                    if {[get_attribute -quiet $via $attr] in $layers} {
                        set cut_vias [add_to_collection $cut_vias $via]
                        break
                    }
                }
            }
            if {[sizeof_collection $cut_wires] + [sizeof_collection $cut_vias] == 0} {continue}
            if {[sizeof_collection $cut_wires]} {set wires [add_to_collection -unique $wires $cut_wires]}
            if {[sizeof_collection $cut_vias]} {set vias [add_to_collection -unique $vias $cut_vias]}
            set clipped_nets [add_to_collection -unique $clipped_nets $net]
            break
        }
    }
    set num_wires [sizeof_collection $wires]
    set num_vias [sizeof_collection $vias]
    if {$num_wires + $num_vias == 0} {return {}}
    puts "ECO CLIP: $num_wires wires and $num_vias vias on [sizeof_collection $clipped_nets] signal nets"
    if {$num_vias} {remove_via $vias}
    if {$num_wires} {remove_net_shape $wires}
    return $clipped_nets
}
proc rf3_copy_reports {dir} {
    global REPORT_DIR
    foreach f [glob -nocomplain -directory $dir *] {
        if {[file isfile $f]} {file copy -force $f $REPORT_DIR}
    }
}

proc rf3_reconnect_open_nets {report} {
    set opens [route_opens $report]
    set names {}
    foreach {line name} [regexp -all -inline -line {^net\((.+)\) has floating ports} [route_file_text $report]] {
        lappend names $name
    }
    set names [lsort -unique $names]
    if {[llength $names] != $opens} {return 0}
    set nets [get_flat_nets -quiet -exact $names]
    set resolved {}
    foreach_in_collection n $nets {
        if {![string equal -nocase [get_attribute -quiet $n net_type] signal]} {return 0}
        lappend resolved [get_object_name $n]
    }
    if {[lsort -unique $resolved] ne $names} {return 0}
    puts "ECO RECONNECT OPEN NETS: $opens signal nets listed by verify_zrt_route"
    route_zrt_eco -nets $nets -reroute modified_nets_only \
        -max_detail_route_iterations [rf3_iterations 5] -reuse_existing_global_route true
    return 1
}

set source_stage [rf3_env AES_ROUTE_FIX_SOURCE route_fix]
set mode [rf3_env AES_ROUTE_FIX_MODE eco]
if {$source_stage ne "route_fix" && $source_stage ne "route"} {fatal "Invalid AES_ROUTE_FIX_SOURCE"}
if {[lsearch -exact {eco opt_eco detail detail_high region local_place targeted ripup clip diagnose auto_clip auto_move auto_refine auto_relayer auto_sweep} $mode] < 0} {
    fatal "Invalid AES_ROUTE_FIX_MODE"
}
# Explicit bootstrap must never replace an existing best checkpoint.
if {$source_stage eq "route" && [file exists $CHECKPOINT_DIR/route_fix.ckpt]} {
    fatal "Best route_fix checkpoint exists; refusing to bootstrap from route"
}
restore_stage $source_stage
route_settings
route_reports $REPORT_DIR/before
set before [route_metrics $REPORT_DIR/before]
rf3_validate $before
route_review $REPORT_DIR/before $before
array set b $before
if {$b(opens)!=0 || $b(pg)!=0 || $b(legality)!=0} {
    rf3_status BLOCKED_UNSAFE_BASELINE $before {}
    fatal "Review open nets, PG or placement before attempting repair"
}
# Refresh markers immediately before diagnostic/repair operations.
verify_zrt_route > $REPORT_DIR/verify_before_repair.rpt
if {[route_drc $REPORT_DIR/verify_before_repair.rpt] != $b(drc)} {
    fatal "Repeated verification changed the baseline DRC count; review first"
}
rf3_markers $REPORT_DIR/before
if {$mode eq "diagnose" || $b(drc)==0} {
    rf3_status NO_CHANGE_CHECKPOINT_RETAINED $before {}
    # No new marker: run_step deliberately does not publish any checkpoint.
    exit 2
}
switch -- $mode {
    eco {route_zrt_eco}
    opt_eco {
        set_fix_hold [all_clocks]
        route_opt -incremental
        pg_connect
        verify_zrt_route > $REPORT_DIR/verify_after_opt.rpt
        if {[route_drc $REPORT_DIR/verify_after_opt.rpt]>0} {route_zrt_eco}
    }
    detail {
        route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations [rf3_iterations 10]
    }
    detail_high {
        set_route_zrt_detail_options -drc_convergence_effort_level high \
            -generate_extra_off_grid_pin_tracks true -check_patchable_drc_from_fixed_shapes true
        route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations 20
    }
    auto_clip -
    auto_move -
    auto_refine -
    auto_relayer -
    auto_sweep {
        if {![rf3_auto_repair $mode $source_stage $before]} {
            rf3_status NO_CHANGE_CHECKPOINT_RETAINED $before {}
            exit 2
        }
    }
    local_place -
    region {
        set box [rf3_region]
        puts "ECO REGION: $box"
        set detail_needed 1
        if {$mode eq "local_place"} {
            set cell_name [rf3_env AES_ROUTE_FIX_CELL {}]
            if {$cell_name eq ""} {
                puts "ECO LOCAL PLACEMENT: $box"
                refine_placement -coordinates [concat {*}$box] -congestion_effort high \
                    -perturbation_level min -ignore_scan
            } else {
                set dx [rf3_env AES_ROUTE_FIX_CELL_DX {}]
                set cell [get_cells -quiet -exact $cell_name]
                if {![regexp {^[+-]?[0-9]+(\.[0-9]+)?$} $dx] || [sizeof_collection $cell] != 1 ||
                    [get_attribute -quiet $cell is_fixed] ne "false"} {
                    fatal "Targeted placement requires one movable cell and a numeric offset"
                }
                set net_name [rf3_env AES_ROUTE_FIX_NETS {}]
                set net [get_flat_nets -quiet -exact $net_name]
                if {[sizeof_collection $net] != 1 ||
                    ![string equal -nocase [get_attribute -quiet $net net_type] signal] ||
                    [lsearch -exact [get_object_name [get_flat_nets -of_objects $cell]] $net_name] < 0} {
                    fatal "Targeted placement requires one signal net attached to $cell_name"
                }
                puts "ECO MOVE CELL: $cell_name dx=$dx from [get_attribute $cell bbox]"
                move_objects -delta [list $dx 0] $cell
                legalize_placement -cells $cell -priority high
                puts "ECO LEGAL CELL: $cell_name [get_attribute $cell bbox]"
                remove_route_by_type -nets $net -signal_detail_route -signal_global_route -keep_frozen_net
            }
            pg_connect
            set place_verify $REPORT_DIR/verify_after_local_place.rpt
            verify_zrt_route > $place_verify
            if {[route_opens $place_verify] > 0} {
                if {[rf3_env AES_ROUTE_FIX_RECONNECT open] ne "listed" || ![rf3_reconnect_open_nets $place_verify]} {
                    route_zrt_eco -open_net_driven true -max_detail_route_iterations [rf3_iterations 5]
                }
                set place_verify $REPORT_DIR/verify_after_reconnect.rpt
                verify_zrt_route > $place_verify
            }
            set detail_needed [expr {[route_drc $place_verify] > 0}]
        }
        if {$detail_needed} {
            route_zrt_detail -incremental true -initial_drc_from_input true \
                -coordinates $box -max_number_iterations [rf3_iterations 5]
        }
    }
    clip -
    targeted -
    ripup {
        # Require explicitly selected signal nets, reviewed in GUI/marker dump.
        # No automatic net-name parsing or PG modifications.
        set names [rf3_env AES_ROUTE_FIX_NETS {}]
        if {[llength $names]==0} {fatal "Set AES_ROUTE_FIX_NETS to reviewed Tcl list of signal net names"}
        set names [lsort -unique $names]
        set nets [get_flat_nets -quiet -exact $names]
        set resolved {}
        foreach_in_collection n $nets {
            set name [get_object_name $n]
            if {![string equal -nocase [get_attribute -quiet $n net_type] signal]} {
                fatal "Targeted ECO requires a signal net: $name"
            }
            lappend resolved $name
        }
        if {[lsort -unique $resolved] ne $names} {fatal "Could not resolve the full set of target nets"}
        puts "ECO SIGNAL NETS: $resolved"
        set eco_options [list -reroute modified_nets_only -max_detail_route_iterations [rf3_iterations 5]]
        set min_route_layer {}
        set avoid_guide {}
        if {$mode eq "ripup"} {
            set avoid_layer [rf3_env AES_ROUTE_FIX_AVOID_LAYER {}]
            set min_route_layer [rf3_env AES_ROUTE_FIX_MIN_LAYER {}]
            if {$avoid_layer ne ""} {
                if {![regexp {^metal([1-9]|10)$} $avoid_layer] || [llength $resolved] != 1} {
                    fatal "AES_ROUTE_FIX_AVOID_LAYER requires a metal layer and one signal net"
                }
                set avoid_box [rf3_region]
                set avoid_guide "aes_route_avoid_$RUN_ID"
                puts "ECO AVOID LAYER: $avoid_layer in $avoid_box"
                create_route_guide -name $avoid_guide -coordinate $avoid_box \
                    -no_signal_layers [list $avoid_layer]
            }
            if {$min_route_layer ne ""} {
                if {![regexp {^metal[2-9]$} $min_route_layer]} {fatal "Invalid AES_ROUTE_FIX_MIN_LAYER"}
                foreach_in_collection n $nets {
                    set lower [get_attribute -quiet $n min_layer]
                    set upper [get_attribute -quiet $n max_layer]
                    if {$lower ni {{} no_min_layer} || $upper ni {{} no_max_layer}} {
                        fatal "Target net already has layer limits: [get_object_name $n]"
                    }
                }
                puts "ECO LAYER MIN: $min_route_layer (pin access allowed)"
                set_net_routing_layer_constraints -min_layer_name $min_route_layer \
                    -max_layer_name metal10 -min_layer_mode allow_pin_connection $nets
            }
            remove_route_by_type -nets $nets -signal_detail_route -signal_global_route -keep_frozen_net
            lappend eco_options -utilize_dangling_wires false
        } elseif {$mode eq "clip"} {
            set nets [rf3_clip_drc_routes $resolved]
            if {[sizeof_collection $nets] == 0} {fatal "No signal route shapes matched the DRC markers"}
            lappend eco_options -reuse_existing_global_route true -utilize_dangling_wires true
        }
        route_zrt_eco -nets $nets {*}$eco_options
        if {$avoid_guide ne ""} {remove_route_guide -name $avoid_guide}
        if {$min_route_layer ne ""} {
            remove_net_routing_layer_constraints $nets
            report_net_routing_layer_constraints $nets > $REPORT_DIR/route_layer_constraints_after.rpt
        }
    }
}
pg_connect
route_reports $REPORT_DIR/candidate
set candidate [route_metrics $REPORT_DIR/candidate]
rf3_validate $candidate
route_review $REPORT_DIR/candidate $candidate
verify_zrt_route > $REPORT_DIR/verify_after_repair.rpt
array set c $candidate
if {[route_drc $REPORT_DIR/verify_after_repair.rpt] != $c(drc)} {fatal "Candidate verification counts disagree"}
rf3_markers $REPORT_DIR/candidate
if {$c(cap)>$b(cap)} {puts "ROUTE_FIX_V3 WARNING: Max capacitance increased: $b(cap) -> $c(cap); inspect report_constraint.rpt"}
if {![rf3_accept $before $candidate]} {
    rf3_status REJECTED_KEEP_PREVIOUS_CHECKPOINT $before $candidate
    puts "No checkpoint published. Review candidate reports; do not run finish."
    exit 2
}
rf3_copy_reports $REPORT_DIR/candidate
route_review $REPORT_DIR $candidate
if {[route_ready $candidate]} {set status ACCEPTED_READY_FOR_FINISH_REVIEW} else {set status ACCEPTED_IMPROVED_NOT_READY_FOR_FINISH}
save_stage
rf3_status $status $before $candidate
exit 0
