# Helpers for the ICC classic route-repair stage. No SDC or PDK edits.
proc route_file_text {path} {
    required $path
    set f [open $path r]; set t [read $f]; close $f
    return $t
}
proc route_count {path pattern} {
    if {![regexp -line -- $pattern [route_file_text $path] match n]} {
        fatal "Cannot parse expected verification summary: $path"
    }
    return $n
}
proc route_drc {path} {
    return [route_count $path {^[ \t]*Total number of DRCs[ \t]*=[ \t]*([0-9]+)[ \t]*$}]
}
proc route_opens {path} {
    return [route_count $path {^[ \t]*Total number of open nets[ \t]*=[ \t]*([0-9]+),}]
}
proc route_pg_errors {path} {
    return [route_count $path {^[ \t]*Checked 2 nets,[ \t]*([0-9]+) have Errors[ \t]*$}]
}
proc route_settings {} {
    global PG_V_LAYER PG_H_LAYER
    set cores 4
    if {[info exists ::env(AES_ROUTE_CORES)]} {set cores $::env(AES_ROUTE_CORES)}
    if {![string is integer -strict $cores] || $cores < 1} {fatal "Invalid AES_ROUTE_CORES"}
    set_host_options -max_cores $cores
    set_propagated_clock [all_clocks]
    set_pnet_options -partial [list $PG_V_LAYER $PG_H_LAYER]
    set_route_zrt_common_options -post_detail_route_redundant_via_insertion off -concurrent_redundant_via_mode off
}
proc route_reports {dir {verified_route {}}} {
    file mkdir $dir
    if {$verified_route eq ""} {
        verify_zrt_route > $dir/verify_zrt_route.rpt
    } else {
        file copy -force $verified_route $dir/verify_zrt_route.rpt
    }
    verify_pg_nets > $dir/verify_pg_nets.rpt
    check_legality > $dir/check_legality.rpt
    report_qor > $dir/report.qor
    check_timing > $dir/check_timing.rpt
    report_timing -delay_type max -max_paths 20 -significant_digits 6 > $dir/setup_detail.rpt
    report_timing -delay_type min -max_paths 20 -significant_digits 6 > $dir/hold_detail.rpt
    report_constraint -all_violators -significant_digits 6 -nosplit > $dir/report_constraint.rpt
}
proc route_metrics {dir} {
    set v $dir/verify_zrt_route.rpt
    set q $dir/report.qor
    set drc [route_drc $v]
    set opens [route_opens $v]
    set setup [route_count $q {^[ \t]*Design[ \t]+WNS:.*Number of Violating Paths:[ \t]*([0-9]+)[ \t]*$}]
    set hold [route_count $q {^[ \t]*Design \(Hold\)[ \t]+WNS:.*Number of Violating Paths:[ \t]*([0-9]+)[ \t]*$}]
    set cap [route_count $q {^[ \t]*Max Cap Violations:[ \t]*([0-9]+)[ \t]*$}]
    set tran [route_count $q {^[ \t]*Max Trans Violations:[ \t]*([0-9]+)[ \t]*$}]
    set pg [route_pg_errors $dir/verify_pg_nets.rpt]
    set legal 0
    set matches [regexp -all -inline -line {^(?:\(fixed placement\)|Number of)[ \t]+(?:Cells Not on Row|Cell Overlaps|Cells overlapping blockages|Orientation Violations|Site Violations|Power Strap Violations)[ \t]*:[ \t]*([0-9]+)[ \t]*$} [route_file_text $dir/check_legality.rpt]]
    if {[llength $matches] != 24} {fatal "Cannot parse 12 legality counters in $dir"}
    foreach {line n} $matches {incr legal $n}
    # Also reject explicitly violated paths even if QoR rounded WNS to zero.
    foreach {type count} [list setup $setup hold $hold] {
        set t [route_file_text $dir/${type}_detail.rpt]
        if {![regexp {slack \(} $t]} {fatal "No timing paths in $type report"}
        if {$count == 0 && [regexp {slack \(VIOLATED} $t]} {set $type 1}
    }
    return [list drc $drc opens $opens setup $setup hold $hold cap $cap transition $tran pg $pg legality $legal]
}
proc route_ready {metrics} {
    array set m $metrics
    # Require zero physical and timing violations; report cap separately (course waiver).
    return [expr {$m(drc)==0 && $m(opens)==0 && $m(setup)==0 && $m(hold)==0 && $m(transition)==0 && $m(pg)==0 && $m(legality)==0}]
}
proc route_review {dir metrics} {
    set f [open $dir/REVIEW_STATUS.txt w]
    foreach {key val} $metrics {puts $f "$key = $val"}
    if {[route_ready $metrics]} {
        puts $f "READY_FOR_FINISH_REVIEW (max capacitance separately reviewed; not signoff)"
    } else {
        puts $f "NOT_READY_FOR_FINISH (review DRC/timing/PG/legality; not signoff)"
    }
    close $f
}
