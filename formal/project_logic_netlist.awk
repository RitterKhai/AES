# Omit only ICC antenna ECO instances whose sole connection is the input A.
$1 == "ANTENNA_X1" {
    if ($0 !~ /^[ \t]*ANTENNA_X1[ \t]+aes_antenna_diode_[0-9]+[ \t]*\([ \t]*\.A[ \t]*\([ \t]*[^() \t]+[ \t]*\)[ \t]*\)[ \t]*;[ \t]*\r?$/ || seen[$2]++) {
        print "Unexpected ANTENNA_X1 statement at line " NR > "/dev/stderr"
        invalid = 1
        exit 2
    }
    print NR "\t" $0 > audit
    count++
    next
}

{
    print
}

END {
    if (invalid || count != expected) {
        print "Expected " expected " antenna instances, found " count + 0 > "/dev/stderr"
        exit 2
    }
}
