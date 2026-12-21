# Select automatic repairs from the DRC objects of the open CEL.
proc rf3_auto_markers {} {
    set markers {}
    foreach_in_collection error [get_drc_errors -quiet] {
        set box [get_attribute -quiet $error bbox]
        if {[llength $box] == 1} {set box [lindex $box 0]}
        if {[llength $box] != 2 || [llength [concat {*}$box]] != 4} {continue}
        set names {}
        foreach_in_collection net [get_attribute -quiet $error nets] {
            if {[string equal -nocase [get_attribute -quiet $net net_type] signal] &&
                ![string match -nocase *frozen* [get_attribute -quiet $net route_mode]]} {
                lappend names [get_object_name $net]
            }
        }
        if {[llength $names]} {
            lappend markers [list $box $names [get_attribute -quiet $error layer_names]]
        }
    }
    return $markers
}

proc rf3_auto_cluster {markers} {
    set best {}
    foreach marker $markers {
        lassign [concat {*}[lindex $marker 0]] x1 y1 x2 y2
        set x [expr {($x1 + $x2) / 2.0}]
        set y [expr {($y1 + $y2) / 2.0}]
        set cluster {}
        foreach neighbor $markers {
            lassign [concat {*}[lindex $neighbor 0]] nx1 ny1 nx2 ny2
            if {abs(($nx1 + $nx2) / 2.0 - $x) <= 9.0 &&
                abs(($ny1 + $ny2) / 2.0 - $y) <= 9.0} {
                lappend cluster $neighbor
            }
        }
        if {[llength $cluster] > [llength $best]} {set best $cluster}
    }
    return $best
}

proc rf3_auto_bounds {markers margin} {
    lassign [concat {*}[lindex [lindex $markers 0] 0]] x1 y1 x2 y2
    foreach marker [lrange $markers 1 end] {
        lassign [concat {*}[lindex $marker 0]] a b c d
        set x1 [expr {min($x1, $a)}]
        set y1 [expr {min($y1, $b)}]
        set x2 [expr {max($x2, $c)}]
        set y2 [expr {max($y2, $d)}]
    }
    return [list [expr {max(0, $x1 - $margin)}] [expr {max(0, $y1 - $margin)}] \
        [expr {$x2 + $margin}] [expr {$y2 + $margin}]]
}

proc rf3_auto_nearby_pin {marker moved} {
    lassign $marker box names
    lassign [concat {*}$box] x1 y1 x2 y2
    set nearest {}
    set best 2.0
    foreach name $names {
        set net [get_flat_nets -quiet -exact $name]
        foreach_in_collection pin [get_flat_pins -of_objects $net] {
            set pin_name [get_object_name $pin]
            set cell_name [file dirname $pin_name]
            if {$cell_name in $moved} {continue}
            set cell [get_cells -quiet -exact $cell_name]
            if {[sizeof_collection $cell] != 1 ||
                [get_attribute -quiet $cell is_fixed] ne "false"} {continue}
            set pin_box [get_attribute -quiet $pin bbox]
            if {[llength $pin_box] != 2 || [llength [concat {*}$pin_box]] != 4} {continue}
            lassign [concat {*}$pin_box] a b c d
            set distance [expr {hypot(max(0, $x1 - $c, $a - $x2), max(0, $y1 - $d, $b - $y2))}]
            if {[get_attribute -quiet $pin direction] eq "out"} {set distance [expr {$distance + 0.25}]}
            if {$distance < $best} {
                set best $distance
                set nearest [list $cell_name $name [expr {($a + $c) / 2.0 - ($x1 + $x2) / 2.0}]]
            }
        }
    }
    return $nearest
}

proc rf3_auto_move {markers variant} {
    lassign [split $variant _] direction limit
    if {$direction ni {away opposite} || $limit ni {1 4}} {fatal "Invalid automatic move variant"}
    set moved {}
    set cells {}
    set nets {}
    foreach marker $markers {
        set nearest [rf3_auto_nearby_pin $marker $moved]
        if {$nearest eq ""} {continue}
        lassign $nearest cell_name net_name offset
        set dx [expr {$offset < 0 ? -3.04 : 3.04}]
        if {$direction eq "opposite"} {set dx [expr {-$dx}]}
        set cell [get_cells -quiet -exact $cell_name]
        puts "AUTO REPAIR MOVE: $cell_name $net_name dx=$dx"
        move_objects -delta [list $dx 0] $cell
        lappend moved $cell_name
        set cells [add_to_collection -unique $cells $cell]
        set nets [add_to_collection -unique $nets [get_flat_nets -quiet -exact $net_name]]
        if {[llength $moved] >= $limit} {break}
    }
    if {![llength $moved]} {return 0}
    legalize_placement -cells $cells -priority high
    remove_route_by_type -nets $nets -signal_detail_route -signal_global_route -keep_frozen_net
    return 1
}

proc rf3_auto_relayer {markers variant} {
    if {$variant ni {cluster cluster_reverse}} {fatal "Invalid automatic layer variant"}
    set reverse [string match *reverse $variant]
    set requests [dict create]
    foreach marker $markers {
        lassign $marker box names layers
        set min_layer 0
        foreach layer [regexp -all -inline {metal(?:10|[1-9])} $layers] {
            set min_layer [expr {max($min_layer, [string range $layer 5 end] + 1)}]
        }
        if {$min_layer < 2 || $min_layer > 9} {continue}
        set name [lindex $names [expr {$reverse ? "end" : 0}]]
        if {[dict exists $requests $name]} {
            set min_layer [expr {max($min_layer, [dict get $requests $name])}]
        }
        dict set requests $name $min_layer
    }
    set constrained {}
    set names {}
    dict for {name layer} $requests {
        set net [get_flat_nets -quiet -exact $name]
        if {[sizeof_collection $net] != 1 ||
            [get_attribute -quiet $net min_layer] ni {{} no_min_layer} ||
            [get_attribute -quiet $net max_layer] ni {{} no_max_layer}} {continue}
        puts "AUTO REPAIR LAYER: $name min=metal$layer (pin access allowed)"
        set_net_routing_layer_constraints -min_layer_name metal$layer \
            -max_layer_name metal10 -min_layer_mode allow_pin_connection $net
        set constrained [add_to_collection -unique $constrained $net]
        lappend names $name
    }
    if {![llength $names]} {return 0}
    set clipped [rf3_clip_drc_routes $names $reverse]
    if {[sizeof_collection $clipped] != 0} {
        route_zrt_eco -nets $clipped -reroute modified_nets_only \
            -max_detail_route_iterations 10 -utilize_dangling_wires false
    }
    remove_net_routing_layer_constraints $constrained
    return [expr {[sizeof_collection $clipped] != 0}]
}

proc rf3_auto_sweep {markers source_stage before} {
    global REPORT_DIR
    array set baseline $before
    if {$baseline(drc) > 30} {return 0}

    # Probe smaller clusters and individual nets when the largest cluster stalls.
    set probes {}
    set remaining $markers
    set first 1
    while {[llength $remaining]} {
        set cluster [rf3_auto_cluster $remaining]
        set outside {}
        set nets {}
        foreach marker $remaining {
            if {$marker in $cluster} {
                lappend nets {*}[lindex $marker 1]
            } else {
                lappend outside $marker
            }
        }
        if {!$first} {
            lappend probes [list [lsort -unique $nets] 0] [list [lsort -unique $nets] 1]
        }
        set first 0
        set remaining $outside
    }
    set frequency [dict create]
    foreach marker $markers {
        foreach name [lsort -unique [lindex $marker 1]] {dict incr frequency $name}
    }
    set ranked {}
    dict for {name count} $frequency {lappend ranked [list $count $name]}
    foreach item [lsort -integer -decreasing -index 0 $ranked] {
        lappend probes [list [list [lindex $item 1]] 0]
    }

    set attempt 0
    foreach probe [lrange $probes 0 11] {
        lassign $probe names reverse
        incr attempt
        set dir $REPORT_DIR/sweep_$attempt
        file mkdir $dir
        if {$attempt > 1} {
            # Discard every unsuccessful in-memory trial and reopen the same CEL.
            close_mw_cel -hierarchy
            close_mw_lib
            restore_stage $source_stage
            route_settings
            verify_zrt_route > $dir/verify_baseline.rpt
            if {[route_drc $dir/verify_baseline.rpt] != $baseline(drc)} {
                fatal "Route sweep did not restore the baseline DRC count"
            }
        }
        puts "AUTO REPAIR SWEEP: trial=$attempt reverse=$reverse nets=$names"
        set nets [rf3_clip_drc_routes $names $reverse]
        if {[sizeof_collection $nets] == 0} {continue}
        route_zrt_eco -nets $nets -reroute modified_nets_only \
            -max_detail_route_iterations 10 -reuse_existing_global_route true -utilize_dangling_wires true
        pg_connect
        verify_zrt_route > $dir/verify_candidate.rpt
        if {[route_drc $dir/verify_candidate.rpt] >= $baseline(drc)} {continue}
        route_reports $dir
        set metrics [route_metrics $dir]
        rf3_validate $metrics
        route_review $dir $metrics
        if {[rf3_accept $before $metrics]} {return 1}
    }
    return 0
}

proc rf3_auto_repair {mode source_stage before} {
    global REPORT_DIR
    set markers [rf3_auto_markers]
    if {![llength $markers]} {return 0}
    set variant [rf3_env AES_ROUTE_FIX_VARIANT all]
    switch -- $mode {
        auto_clip {
            if {$variant ni {all reverse cluster cluster_reverse}} {fatal "Invalid automatic clip variant"}
            if {[string match cluster* $variant]} {set markers [rf3_auto_cluster $markers]}
            set names {}
            foreach marker $markers {lappend names {*}[lindex $marker 1]}
            set nets [rf3_clip_drc_routes [lsort -unique $names] [string match *reverse $variant]]
            if {[sizeof_collection $nets] == 0} {return 0}
            route_zrt_eco -nets $nets -reroute modified_nets_only \
                -max_detail_route_iterations 10 -reuse_existing_global_route true -utilize_dangling_wires true
        }
        auto_move {
            set cluster [rf3_auto_cluster $markers]
            if {![rf3_auto_move $cluster $variant]} {return 0}
            pg_connect
            if {[string match *_listed $variant]} {
                set report $REPORT_DIR/verify_after_auto_move.rpt
                verify_zrt_route > $report
                if {[route_opens $report] > 0} {
                    if {![rf3_reconnect_open_nets $report]} {
                        route_zrt_eco -open_net_driven true -max_detail_route_iterations 10
                    }
                    set report $REPORT_DIR/verify_after_auto_reconnect.rpt
                    verify_zrt_route > $report
                }
                if {[route_drc $report] > 0} {
                    lassign [rf3_auto_bounds $cluster 2.5] x1 y1 x2 y2
                    set box [list [list $x1 $y1] [list $x2 $y2]]
                    route_zrt_detail -incremental true -initial_drc_from_input true \
                        -coordinates $box -max_number_iterations 5
                }
            } else {
                route_zrt_eco -open_net_driven true -max_detail_route_iterations 10
            }
        }
        auto_relayer {
            return [rf3_auto_relayer [rf3_auto_cluster $markers] $variant]
        }
        auto_sweep {
            return [rf3_auto_sweep $markers $source_stage $before]
        }
        auto_refine {
            set cluster [rf3_auto_cluster $markers]
            set bounds [rf3_auto_bounds $cluster 2.5]
            puts "AUTO REPAIR REGION: $bounds"
            refine_placement -coordinates $bounds -congestion_effort high -perturbation_level min -ignore_scan
            pg_connect
            route_zrt_eco -open_net_driven true -max_detail_route_iterations 10
            lassign $bounds x1 y1 x2 y2
            set box [list [list $x1 $y1] [list $x2 $y2]]
            verify_zrt_route > $REPORT_DIR/verify_after_auto_refine.rpt
            if {[route_drc $REPORT_DIR/verify_after_auto_refine.rpt] > 0} {
                route_zrt_detail -incremental true -initial_drc_from_input true -coordinates $box -max_number_iterations 5
            }
        }
    }
    return 1
}
