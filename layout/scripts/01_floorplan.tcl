source [file join [file dirname [info script]] common.tcl]
restore_stage import
create_floorplan -control_type aspect_ratio -core_aspect_ratio $CORE_ASPECT -core_utilization $CORE_UTIL -flip_first_row -left_io2core $IO_MARGIN -right_io2core $IO_MARGIN -top_io2core $IO_MARGIN -bottom_io2core $IO_MARGIN
# AES has no IO pad ring / hard macro; assign block-level signal pins.
create_fp_placement
place_fp_pins -block_level
check_fp_pin_assignment -block_level > $REPORT_DIR/check_fp_pin_assignment.rpt
report_area > $REPORT_DIR/report.area
save_stage
exit 0
