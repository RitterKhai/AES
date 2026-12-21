# ICC uses -hsc @ to identify literal slashes in local net names in its SDC.
# PrimeTime reads those names from SPEF only when each local slash has three
# backslashes. Leave the hierarchy separators and the RC data untouched.
BEGIN {
    escape = sprintf("%c%c%c", 92, 92, 92)
    print "spef_id\ticc_name\tprimetime_name" > mapping_file
}
FNR == NR {
    if ($1 != "set_resistance" || $4 != "-hsc" || $5 != "@") next
    token = $6
    sub(/\]\r?$/, "", token)
    if (NF != 6 || split(token, names, "@") != 2 ||
        names[1] !~ /^[[:alnum:]_\/]+$/ || names[2] !~ /^[[:alnum:]_]+\/[[:alnum:]_]+$/) {
        print "Unknown ICC escaped net syntax at SDC line " FNR > "/dev/stderr"
        invalid = 1
        next
    }
    name = names[1] "/" names[2]
    slash = index(names[2], "/")
    aliases[name] = names[1] "/" substr(names[2], 1, slash - 1) escape substr(names[2], slash)
    next
}
/^\*NAME_MAP([[:space:]]|$)/ {in_name_map = 1}
/^\*(PORTS|D_NET)([[:space:]]|$)/ {in_name_map = 0}
in_name_map && $1 ~ /^\*[[:digit:]]+$/ && ($2 in aliases) {
    if (NF != 2 || seen[$2]++) {
        print "Ambiguous ICC SPEF name-map entry at line " FNR > "/dev/stderr"
        invalid = 1
    }
    print $1 "\t" $2 "\t" aliases[$2] >> mapping_file
    ids[$1] = 1
    print $1 " " aliases[$2]
    next
}
/^\*D_NET[[:space:]]/ && ($2 in ids) {dnet[$2]++}
{print}
END {
    for (name in aliases) {
        if (seen[name] != 1) {
            print "Missing or duplicated ICC SPEF net name " name > "/dev/stderr"
            invalid = 1
        }
    }
    for (id in ids) {
        if (dnet[id] != 1) {
            print "Missing or duplicated RC network for " id > "/dev/stderr"
            invalid = 1
        }
    }
    if (invalid) exit 2
}
