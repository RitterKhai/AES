# Replace only date header lines with the approved bytes so the Layout input
# signature can remain stable. The caller compares the entire result bytewise.
function date_header() {
    return FNR <= 32 && ($0 ~ /^[[:space:]]*\/\/[[:space:]]*Date[[:space:]]*:/ ||
        $0 ~ /^[[:space:]]*# Created by write_sdc on /)
}
FNR == NR {
    if (date_header()) dates[++saved] = $0
    next
}
date_header() { print dates[++restored]; next }
{ print }
END {
    if (saved != restored) {
        print "Unexpected number of synthesis date headers" > "/dev/stderr"
        exit 2
    }
}
