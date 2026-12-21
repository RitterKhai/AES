set sh_continue_on_error false
source [file join [file dirname [file normalize [info script]]] .. layout_config.tcl]
proc fatal {msg} {puts stderr "LAYOUT ERROR: $msg"; exit 2}
proc required {path} {if {![file isfile $path] || [file size $path] == 0} {fatal "Missing/empty file: $path"}}
proc sha {path} {return [lindex [exec sha256sum -- $path] 0]}
proc assert_hash {path expected} {required $path; if {[sha $path] ne $expected} {fatal "SHA256 mismatch: $path (not the approved synthesis/library)"}}
if {![info exists ::env(ICC_STEP)] || ![info exists ::env(ICC_RUN_ID)]} {fatal "Use make or run_step.sh"}
set STEP $::env(ICC_STEP)
set RUN_ID $::env(ICC_RUN_ID)
set REPORT_DIR $LAYOUT_ROOT/reports_nangate45/$STEP/$RUN_ID
set OUTPUT_DIR $LAYOUT_ROOT/outputs_nangate45/$RUN_ID
set CHECKPOINT_DIR $LAYOUT_ROOT/checkpoints_nangate45
set WORK_ROOT $::env(HOME)/aes_icc_build_nangate45
file mkdir $REPORT_DIR $CHECKPOINT_DIR $WORK_ROOT
# Do not alter INPUT_SIGNATURE: existing import checkpoint remains compatible.
set floorplan_config [list $CORE_UTIL $CORE_ASPECT $IO_MARGIN]
set config_file [open $REPORT_DIR/FLOORPLAN_CONFIG.txt w]
puts $config_file $floorplan_config
close $config_file
puts "FLOORPLAN CONFIG: utilization=$CORE_UTIL aspect=$CORE_ASPECT margin=$IO_MARGIN"
# A downstream batch run must use a floorplan made with this configuration.
# GUI inspection may still open old checkpoint pointers.
if {$STEP ne "import" && $STEP ne "floorplan" && $STEP ne "gui"} {
    set fp_ptr $CHECKPOINT_DIR/floorplan.ckpt
    required $fp_ptr
    set f [open $fp_ptr r]; set fp_info [read $f]; close $f
    if {[llength $fp_info] != 3 || ![regexp {^aes_top_floorplan_([0-9]{8}_[0-9]{6}_[0-9]+)$} [lindex $fp_info 1] match fp_id]} {
        fatal "Invalid floorplan checkpoint; rerun make floorplan"
    }
    set fp_cfg $LAYOUT_ROOT/reports_nangate45/floorplan/$fp_id/FLOORPLAN_CONFIG.txt
    if {![file isfile $fp_cfg]} {fatal "Old floorplan configuration is not recorded; rerun make floorplan"}
    set f [open $fp_cfg r]; set saved_cfg [string trim [read $f]]; close $f
    if {$saved_cfg ne $floorplan_config} {fatal "Floorplan settings changed; rerun make floorplan and downstream stages"}
}
foreach p [list $LIB_DB $NETLIST $SDC $TECH_FILE $TLU_MAX $TECH2ITF_MAP $GDS_MAP $SYNTH_OUT/synthesis.done] {required $p}
set f [open $SYNTH_OUT/synthesis.done r]; set done [read $f]; close $f
if {[string trim $done] ne "NANGATE45_SYNTHESIS_COMPLETED_REVIEW_REPORTS"} {fatal "Wrong synthesis completion marker"}
assert_hash $LIB_DB $EXPECT_DB
assert_hash $NETLIST $EXPECT_NETLIST
assert_hash $SDC $EXPECT_SDC
foreach view {CEL FRAM} {if {![file isdirectory $MW_REF/$view]} {fatal "Missing MW $view: $MW_REF"}}
set INPUT_SIGNATURE [list $TOP_NAME $MW_REF]
foreach p [list $LIB_DB $NETLIST $SDC $TECH_FILE $TLU_MAX $TECH2ITF_MAP $GDS_MAP] {lappend INPUT_SIGNATURE [list $p [sha $p]]}
set_app_var search_path [concat [list [file dirname $LIB_DB]] $search_path]
set_app_var target_library [list $LIB_DB]
set_app_var link_library [concat [list *] $target_library]
proc configure_rc {} {
    global TLU_MAX TECH2ITF_MAP
    # The lecturer supplies one TLU+ only, identical to the lab setup.
    set_tlu_plus_files -max_tluplus $TLU_MAX -tech2itf_map $TECH2ITF_MAP
}
proc restore_stage {prev} {
    global CHECKPOINT_DIR INPUT_SIGNATURE MW_LIB
    set p $CHECKPOINT_DIR/$prev.ckpt
    required $p
    set f [open $p r]; set info [read $f]; close $f
    if {[llength $info] != 3} {fatal "Invalid checkpoint: $p"}
    set MW_LIB [lindex $info 0]; set cell [lindex $info 1]
    if {[lindex $info 2] ne $INPUT_SIGNATURE} {fatal "Inputs changed; rerun import"}
    if {![file isdirectory $MW_LIB]} {fatal "Native MW library missing: $MW_LIB"}
    open_mw_lib $MW_LIB
    open_mw_cel $cell
    configure_rc
    puts "RESTORED $prev: $MW_LIB / $cell"
}
proc publish_marker {cell} {
    global STEP RUN_ID MW_LIB INPUT_SIGNATURE CHECKPOINT_DIR
    set f [open $CHECKPOINT_DIR/$STEP.$RUN_ID.tmp w]
    puts $f [list $MW_LIB $cell $INPUT_SIGNATURE]; close $f
    puts "STEP COMPLETE: $STEP (execution only; review reports)"
}
proc save_stage {} {
    global STEP RUN_ID TOP_NAME
    set cell ${TOP_NAME}_${STEP}_${RUN_ID}
    save_mw_cel -as $cell
    close_mw_lib
    publish_marker $cell
}
proc pg_connect {{ports 0}} {
    if {$ports} {
        derive_pg_connection -power_net VDD -ground_net VSS -power_pin VDD -ground_pin VSS -create_ports top
    } else {
        derive_pg_connection -power_net VDD -ground_net VSS -power_pin VDD -ground_pin VSS
    }
}
proc timing_reports {} {
    global REPORT_DIR
    report_timing -delay_type max -max_paths 20 -significant_digits 6 > $REPORT_DIR/report.timing_setup
    report_timing -delay_type min -max_paths 20 -significant_digits 6 > $REPORT_DIR/report.timing_hold
    report_qor > $REPORT_DIR/report.qor
    check_timing > $REPORT_DIR/check_timing.rpt
}
proc design_report {} {
    global REPORT_DIR
    redirect -file $REPORT_DIR/check_design.rpt {set rc [check_design]; puts "check_design return: $rc"}
    if {$rc eq "0"} {fatal "check_design returned 0"}
    report_area > $REPORT_DIR/report.area
}
