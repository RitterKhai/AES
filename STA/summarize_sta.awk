# The first report is PrimeTime's parasitic coverage table. The second is its
# full-design timing summary. Missing or incomplete report data is an error.
FNR == NR && /- Pin to pin nets/ {
    split($0, columns, "|")
    if (columns[2] !~ /^[[:space:]]*[0-9]+[[:space:]]*$/ ||
        columns[6] !~ /^[[:space:]]*[0-9]+[[:space:]]*$/) exit 2
    nets += columns[2]
    missing += columns[6]
    rows++
    next
}
FNR == NR {next}
/^No (setup|hold) violations found\./ {
    mode = $2
    wns[mode] = tns[mode] = "0.000000"
    count[mode] = 0
    mode = ""
}
/^Setup violations/ {mode = "setup"}
/^Hold violations/ {mode = "hold"}
$1 == "WNS" && mode != "" {wns[mode] = $2}
$1 == "TNS" && mode != "" {tns[mode] = $2}
$1 == "NUM" && mode != "" {count[mode] = $2}
END {
    if (rows != 2 || nets < 1 || !("setup" in wns) || !("setup" in tns) || !("setup" in count) ||
        !("hold" in wns) || !("hold" in tns) || !("hold" in count)) exit 2
    for (mode in count) {
        if (count[mode] !~ /^[0-9]+$/ || wns[mode] !~ /^-?[0-9]+\.[0-9]+$/ ||
            tns[mode] !~ /^-?[0-9]+\.[0-9]+$/) exit 2
    }
    print "pin_to_pin_nets=" nets
    print "pin_to_pin_nets_without_rc=" missing + 0
    print "setup_wns_ns=" wns["setup"]
    print "setup_tns_ns=" tns["setup"]
    print "setup_violating_endpoints=" count["setup"]
    print "hold_wns_ns=" wns["hold"]
    print "hold_tns_ns=" tns["hold"]
    print "hold_violating_endpoints=" count["hold"]
    if (missing) exit 2
    if (count["setup"] || count["hold"]) print "timing_status=TIMING_VIOLATIONS"
    else print "timing_status=TIMING_CLEAN_AT_ANALYZED_CORNER"
}
