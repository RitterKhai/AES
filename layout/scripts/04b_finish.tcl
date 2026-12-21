source [file join [file dirname [info script]] common.tcl]
source [file join [file dirname [info script]] route_review.tcl]
restore_stage $::env(ICC_FINISH_FROM)
route_settings
# Re-check the selected physical checkpoint before filler insertion.
route_reports $REPORT_DIR/before
set before [route_metrics $REPORT_DIR/before]
route_review $REPORT_DIR/before $before
if {![route_ready $before]} {fatal "Selected route checkpoint still has blocking violations. Review reports; do not finish."}
insert_stdcell_filler -respect_keepout -cell_without_metal $FILLERS -connect_to_power VDD -connect_to_ground VSS
pg_connect
set verify_after_fillers $REPORT_DIR/verify_after_fillers.rpt
verify_zrt_route > $verify_after_fillers
if {[route_drc $verify_after_fillers] > 0} {
    route_zrt_detail -incremental true -initial_drc_from_input true -max_number_iterations 10
    pg_connect
    route_reports $REPORT_DIR
} else {
    # The physical CEL has remained unchanged since the whole-design check.
    route_reports $REPORT_DIR $verify_after_fillers
}
set final [route_metrics $REPORT_DIR]
route_review $REPORT_DIR $final
if {![route_ready $final]} {
    save_mw_cel -as ${TOP_NAME}_finish_review_${RUN_ID}
    fatal "Finishing introduced blocking violations; review candidate, no finish checkpoint published."
}
save_stage
exit 0
