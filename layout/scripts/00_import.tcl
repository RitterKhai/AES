source [file join [file dirname [info script]] common.tcl]
set MW_LIB $WORK_ROOT/aes_${RUN_ID}.mw
if {[file exists $MW_LIB]} {fatal "MW library already exists: $MW_LIB"}
create_mw_lib -technology $TECH_FILE -mw_reference_library [list $MW_REF] -bus_naming_style {[%d]} -open $MW_LIB
import_designs -format verilog -top $TOP_NAME -cel $TOP_NAME $NETLIST
if {[sizeof_collection [get_libs -quiet $LIB_NAME]] != 1} {fatal "Nangate typical logical library not loaded"}
# Every leaf cell type from the audited synthesis netlist must exist logically/physically.
set f [open $LAYOUT_ROOT/scripts/expected_cells.txt r]; set refs [split [string trim [read $f]] "\n"]; close $f
foreach ref $refs {
    if {[sizeof_collection [get_lib_cells -quiet $LIB_NAME/$ref]] != 1} {fatal "Missing logical cell: $ref"}
    foreach view {CEL FRAM} {if {[llength [glob -nocomplain -directory $MW_REF/$view ${ref}:*]] == 0} {fatal "Missing physical $view cell: $ref"}}
}
configure_rc
read_sdc -version Latest $SDC
if {[sizeof_collection [get_clocks -quiet clk]] != 1} {fatal "Missing clk after read_sdc"}
if {abs([get_attribute [get_clocks clk] period] - 10.0) > 0.00001} {fatal "Expected 10 ns clock"}
report_mw_lib > $REPORT_DIR/report_mw_lib.rpt
list_libs > $REPORT_DIR/libraries_loaded.rpt
# check_library previously failed LCSH-3 (LC installation), not a cell mismatch.
set f [open $REPORT_DIR/check_library_NOT_RUN.txt w]; puts $f "Deferred: known LCSH-3 on this VM. Logical/physical cell checks performed instead; not full library validation."; close $f
check_tlu_plus_files > $REPORT_DIR/check_tlu_plus.rpt
report_reference > $REPORT_DIR/report_reference.rpt
report_clock > $REPORT_DIR/report_clock.rpt
design_report
timing_reports
save_stage
exit 0
