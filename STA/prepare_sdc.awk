# ICC write_sdc emits lumped net RC as well as the functional constraints.
# PrimeTime reads the distributed RC from the same release's SPEF instead.
{
    sub(/\r$/, "")
}
/^set_resistance[[:space:]]/ {
    if ($0 !~ /\[get_nets[[:space:]]/) {
        print "Unexpected set_resistance in ICC SDC at line " NR > "/dev/stderr"
        invalid = 1
    }
    resistance++
    next
}
/^set_load[[:space:]].*\[get_nets[[:space:]]/ {
    net_load++
    next
}
/^set_load[[:space:]]/ {
    if ($0 !~ /\[get_ports[[:space:]]/) {
        print "Unexpected set_load target in ICC SDC at line " NR > "/dev/stderr"
        invalid = 1
    }
    port_load++
}
{ print }
END {
    print "Removed ICC lumped net loads: " net_load + 0 > info
    print "Removed ICC lumped net resistances: " resistance + 0 > info
    print "Retained top-level port loads: " port_load + 0 > info
    if (invalid || !port_load || net_load != resistance) {
        print "Unexpected ICC SDC RC/port-load structure" > "/dev/stderr"
        exit 2
    }
}
