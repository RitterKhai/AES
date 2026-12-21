set sh_continue_on_error false
source [file join $::env(AES_PROJECT) layout layout_config.tcl]

proc fatal {message} { puts stderr "VERIFY ERROR: $message"; exit 2 }
proc required {path} {
    if {![file isfile $path] || [file size $path] == 0} { fatal "Missing or empty $path" }
}
source [file join $LAYOUT_ROOT scripts route_review.tcl]

set signature [list $TOP_NAME $MW_REF]
foreach path [list $LIB_DB $NETLIST $SDC $TECH_FILE $TLU_MAX $TECH2ITF_MAP $GDS_MAP] {
    required $path
    lappend signature [list $path [lindex [exec sha256sum -- $path] 0]]
}
if {$signature ne [lindex $::env(AES_VERIFY_SIGNATURE) 0]} {
    fatal "Export checkpoint input signature differs from the installed layout kit"
}
set_app_var search_path [concat [list [file dirname $LIB_DB]] $search_path]
set_app_var target_library [list $LIB_DB]
set_app_var link_library [concat [list *] $target_library]

set report_dir $::env(AES_VERIFY_DIR)
open_mw_lib $::env(AES_VERIFY_LIB)
open_mw_cel $::env(AES_VERIFY_CELL)
puts "VERIFY_RESTORED: $::env(AES_VERIFY_LIB) / $::env(AES_VERIFY_CELL)"
set_tlu_plus_files -max_tluplus $TLU_MAX -tech2itf_map $TECH2ITF_MAP
route_settings
if {[extract_rc] == 0} { fatal "RC extraction failed" }
route_reports $report_dir
set metrics [route_metrics $report_dir]
route_review $report_dir $metrics
verify_lvs -check_open_locator -check_short_locator > $report_dir/verify_lvs_in_design.rpt

if {![route_ready $metrics] || [dict get $metrics cap] != 0} {
    fatal "Export CEL failed the layout and max-cap gate"
}
close_mw_lib
puts "ICC_VERIFY_COMPLETE: $metrics"
exit 0
