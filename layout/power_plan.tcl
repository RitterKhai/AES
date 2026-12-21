# AES core-only PDN, ICC classic. No physical IO/power pad cells.
# Preserve existing ring/strap constraints and provisional power budget.
# Stop immediately on explicit tool failure; launcher also scans Error: messages.
proc pg_require {label command} {
    if {[catch {uplevel 1 $command} result]} {fatal "$label failed: $result"}
    if {$result eq "0"} {fatal "$label returned 0"}
    puts "PG COMMAND COMPLETE: $label (review physical reports)"
}
pg_require derive_pg_connection {pg_connect 1}
foreach {layer direction} [list $PG_H_LAYER horizontal $PG_V_LAYER vertical] {
    pg_require "rail constraints $layer" [list set_fp_rail_constraints -add_layer -layer $layer -direction $direction -max_strap $PG_MAX_STRAPS -min_strap $PG_MIN_STRAPS -max_width $PG_STRAP_WIDTH -min_width $PG_STRAP_WIDTH -spacing minimum]
}
pg_require ring_constraints [list set_fp_rail_constraints -set_ring -nets {VDD VSS} -horizontal_ring_layer [list $PG_H_LAYER] -vertical_ring_layer [list $PG_V_LAYER] -ring_width $PG_RING_WIDTH -ring_offset $PG_RING_OFFSET -extend_strap core_ring]
# Virtual supply sources at strap ends; do not insert real IO pad macros.
pg_require synthesize_fp_rail [list synthesize_fp_rail -nets {VDD VSS} -voltage_supply $PG_VOLTAGE -synthesize_power_plan -power_budget $PG_BUDGET_MW -create_virtual_rails metal1 -synthesize_power_pads -use_strap_ends_as_pads]
pg_require commit_fp_rail {commit_fp_rail}
pg_require pnet_options [list set_pnet_options -partial [list $PG_V_LAYER $PG_H_LAYER]]
# Move/legalize the cells BEFORE making the standard-cell rails.
pg_require incremental_floorplan_placement {create_fp_placement -incremental all}
pg_require logical_pg_refresh {pg_connect}
pg_require preroute_instances {preroute_instances -ignore_macros -ignore_cover_cells -primary_routing_layer pin -extend_for_multiple_connections -extension_gap 16}
pg_require preroute_standard_cells {preroute_standard_cells -extend_for_multiple_connections -extension_gap 16 -connect horizontal -remove_floating_pieces -do_not_route_over_macros -fill_empty_rows -port_filter_mode off -cell_master_filter_mode off -cell_instance_filter_mode off -voltage_area_filter_mode off -route_type {P/G Std. Cell Pin Conn}}
