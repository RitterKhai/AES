# AES-128 RTL equivalence against an explicitly selected Nangate45 implementation.
set RTL_ROOT $::env(AES_FORMAL_ROOT)
set FORMAL_ROOT $::env(AES_FORMAL_RESULT)
set TOP_NAME aes_top
set REPORT_DIR $FORMAL_ROOT/reports
set SESSION_DIR $FORMAL_ROOT/sessions
file mkdir $REPORT_DIR $SESSION_DIR
set PASS_FILE $FORMAL_ROOT/formality.pass
file delete -force $PASS_FILE
proc fatal {msg} { puts stderr "FORMALITY ERROR: $msg"; exit 2 }
proc required {path} {
    if {![file isfile $path] || [file size $path] == 0} { fatal "Missing/empty input: $path" }
}
# The wrapper supplies the SVF of the selected DC run and its Nangate45 library.
set LIB_DB $::env(AES_FORMAL_DB)
set SVF_FILE $::env(AES_FORMAL_SVF)
set NETLIST_FILE $::env(AES_FORMAL_IMPL)
foreach f [list $LIB_DB $SVF_FILE $NETLIST_FILE] { required $f }
source $FORMAL_ROOT/rtl_files.tcl
set RTL_FILES [list]
foreach rel $RTL_RELATIVE_FILES {
    set f [file join $RTL_ROOT $rel]
    required $f
    lappend RTL_FILES $f
}
# Record the full set of reference/implementation inputs.
set INPUT_HASH [eval exec sha256sum [list $NETLIST_FILE $LIB_DB $SVF_FILE] $RTL_FILES]
set manifest [open $REPORT_DIR/inputs.sha256 w]
puts $manifest $INPUT_HASH
close $manifest
puts "TOP=$TOP_NAME RTL_COUNT=[llength $RTL_FILES]"
puts "LIB_DB=$LIB_DB\nSVF=$SVF_FILE\nNETLIST=$NETLIST_FILE"
# Auto setup must precede SVF and design reading.
if {[catch {
    set synopsys_auto_setup true
    set hdlin_unresolved_modules error
    set_svf $SVF_FILE
    read_db $LIB_DB
    read_sverilog -r -define SYNTHESIS $RTL_FILES
    set_top r:/WORK/$TOP_NAME
    read_verilog -i -netlist $NETLIST_FILE
    set_top i:/WORK/$TOP_NAME
} msg]} { fatal $msg }
# Do not turn missing logic into black boxes or force matches.
report_black_boxes > $REPORT_DIR/report.black_boxes.rpt
if {[llength [info commands report_setup_status]]} {
    report_setup_status > $REPORT_DIR/report.setup_status.rpt
}
if {[catch {match} msg]} { fatal "match: $msg" }
report_unmatched_points > $REPORT_DIR/report.unmatched_points.rpt
if {[catch {set result [verify]} msg]} { fatal "verify: $msg" }
# Detailed point reports only when necessary; summary remains in the log.
if {[llength [info commands report_verification]]} {
    report_verification > $REPORT_DIR/report.verification.rpt
}
if {[llength [info commands report_guidance]]} {
    report_guidance > $REPORT_DIR/report.guidance.rpt
}
set ok [expr {[lsearch -exact {1 true yes pass passed succeeded} [string tolower [string trim $result]]] >= 0}]
if {$ok} {
    if {[catch {save_session -replace $SESSION_DIR/aes_PASS} msg]} { puts "WARNING: save_session: $msg" }
    # The wrapper verifies these hashes before layout. Inspect black-box report as well.
    set fd [open $PASS_FILE w]
    puts $fd $INPUT_HASH
    close $fd
    puts "FORMALITY RESULT: PASS / EQUIVALENT"
    exit 0
}
foreach item {failing aborted unmatched} {
    if {[catch {report_${item}_points > $REPORT_DIR/report.${item}_points.rpt} msg]} { puts "WARNING: $msg" }
}
catch {save_session -replace $SESSION_DIR/aes_FAIL}
puts stderr "FORMALITY RESULT: FAIL / NOT PROVEN (verify=$result)"
exit 2
