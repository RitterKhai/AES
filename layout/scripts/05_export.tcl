source [file join [file dirname [info script]] common.tcl]
restore_stage check
file mkdir $OUTPUT_DIR
set f [open $CHECKPOINT_DIR/check.ckpt r]
set source_cell [lindex [read $f] 1]
close $f
# Each export uses a fresh MW CEL; avoid overwriting the checked snapshot.
set stream_cell ${TOP_NAME}_g_${RUN_ID}
save_mw_cel -as $stream_cell
# Export the current design, then stream the saved physical cell; GDS root may
# use the snapshot name. A manifest records the exact cell name.
write_verilog -unconnected_ports -diode_ports -wire_declaration -keep_backslash_before_hiersep -no_physical_only_cells $OUTPUT_DIR/aes_top_layout.v
write_sdc $OUTPUT_DIR/aes_top_layout.sdc
write_def -output $OUTPUT_DIR/aes_top_layout.def -rows_tracks_gcells -components \
    -pins -vias -nondefault_rule -blockages -specialnets -nets -routed_nets -no_legalize
set_propagated_clock [all_clocks]
if {[extract_rc] eq "0"} {
    fatal "RC extraction failed; inspect the ICC log and native scratch space"
}
if {[write_sdf -version 2.1 -significant_digits 6 $OUTPUT_DIR/aes_top_layout.sdf] eq "0"} {
    fatal "SDF export failed"
}
if {[write_parasitics -format SPEF -output $OUTPUT_DIR/aes_top_layout.spef] eq "0"} {
    fatal "SPEF export failed"
}
# The stream writer opens the explicitly named Milkyway library itself.
close_mw_lib
set_write_stream_options -map_layer $GDS_MAP -child_depth 20 -flatten_via
if {[write_stream -format gds -lib_name $MW_LIB -cells [list $stream_cell] $OUTPUT_DIR/aes_top_layout.gds] == 0} {
    fatal "GDS stream-out failed for $stream_cell"
}
foreach n {v sdc sdf def spef gds} {required $OUTPUT_DIR/aes_top_layout.$n}
set f [open $OUTPUT_DIR/EXPORT_INFO.txt w]
puts $f "Run ID: $RUN_ID"
puts $f "Logical top: $TOP_NAME"
puts $f "Streamed CEL: $stream_cell"
puts $f "Checked source CEL: $source_cell"
puts $f "Floorplan configuration: $floorplan_config"
puts $f "GDS layer map SHA-256: [sha $GDS_MAP]"
foreach n {v sdc sdf def spef gds} {
    set path $OUTPUT_DIR/aes_top_layout.$n
    puts $f "[file tail $path] [file size $path] bytes SHA-256 [sha $path]"
}
puts $f "Engineering export. Foundry signoff requires independent verification."
close $f
publish_marker $stream_cell
exit 0
