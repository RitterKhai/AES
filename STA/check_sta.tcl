# Synopsys PrimeTime post-route STA for the hash-checked AES layout export.
proc require_success {label command} {
    set result [uplevel 1 $command]
    if {$result eq "0"} {
        error "$label returned failure"
    }
    return $result
}

proc run_sta {} {
    set release $::env(AES_STA_RELEASE)
    set library $::env(AES_STA_LIBRARY)
    set top $::env(AES_STA_TOP)
    set_app_var search_path [concat [list [file dirname $library]] $::search_path]
    set_app_var link_path [list * $library]

    puts "AES_STA_EXPORT=$::env(AES_STA_RELEASE_ID)"
    require_success "read_verilog" [list read_verilog [file join $release aes_top_layout.v]]
    require_success "link_design" [list link_design $top]
    if {[get_object_name [current_design]] ne $top} {
        error "Unexpected current design"
    }

    require_success "read_sdc" [list read_sdc aes_top_sta.sdc]
    set clock [get_clocks -quiet clk]
    if {[sizeof_collection $clock] != 1 || [sizeof_collection [all_clocks]] != 1} {
        error "Expected the single exported clk clock"
    }
    set period [get_attribute $clock period]
    if {abs($period - 10.0) > 1.0e-6} {
        error "Expected a 10 ns clock, got $period"
    }
    set_propagated_clock $clock
    puts "AES_STA_CLOCK_PERIOD_NS=$period"

    require_success "read_parasitics" [list read_parasitics -format spef $::env(AES_STA_SPEF)]
    update_timing -full

    redirect -file report_units.rpt {report_units}
    redirect -file report_design.rpt {report_design}
    redirect -file report_clock.rpt {report_clock}
    redirect -file check_timing.rpt {check_timing -verbose}
    redirect -file report_annotated_parasitics.rpt {report_annotated_parasitics -check}
    redirect -file report_disable_timing.rpt {report_disable_timing -nosplit}
    redirect -file report_analysis_coverage.rpt {report_analysis_coverage}
    redirect -file report_untested_checks.rpt {report_analysis_coverage -status_details untested -nosplit}
    redirect -file report_global_timing.rpt {report_global_timing -significant_digits 6}
    redirect -file report_constraint.rpt {report_constraint -all_violators -significant_digits 6}
    redirect -file report_min_pulse_width.rpt {report_min_pulse_width}

    foreach {type label} {max setup min hold} {
        redirect -file report_timing_${label}.rpt {
            report_timing -delay_type $type -path_type full_clock_expanded -significant_digits 6 \
                -max_paths 20 -nworst 1 -slack_lesser_than 1.0e10 -nets -input_pins -transition_time -capacitance
        }
        redirect -file report_violations_${label}.rpt {
            report_timing -delay_type $type -path_type summary -significant_digits 6 \
                -slack_lesser_than 0.0 -max_paths 100 -nworst 1
        }
        set worst [get_timing_paths -delay_type $type -max_paths 1 -nworst 1]
        if {[sizeof_collection $worst] != 1} {error "No $label timing path"}
        puts [format "AES_STA_WORST_%s_SLACK_NS=%.9f" [string toupper $label] [get_attribute $worst slack]]
    }
}

if {[catch {run_sta} detail]} {
    puts stderr "AES_STA_FAILED: $detail"
    puts stderr $::errorInfo
    exit 1
}
puts "AES_STA_REPORTS_COMPLETE"
exit
