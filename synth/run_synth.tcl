# =============================================================================
# Cadence Genus synthesis flow for the verified AES-128 combined top.
#
# Expected repository layout:
#   <project-root>/
#     aes_top.sv
#     encrypt/key128/*.sv
#     decrypt/key128/*.sv
#     synth/
#       run_synth.tcl
#       constraints.sdc
#       rtl_sources.list
#       aes_synth_top.sv
#       aes_ppa_top.sv
#
# Run with:
#   make run
# or directly:
#   genus -files run_synth.tcl -log logs/synth.log
# =============================================================================

proc env_or_default {name default_value} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $default_value
}

set SCRIPT_DIR   [file dirname [file normalize [info script]]]
set PROJECT_ROOT [file normalize [file join $SCRIPT_DIR ".."]]

set REPORT_DIR [file join $SCRIPT_DIR "reports"]
set OUTPUT_DIR [file join $SCRIPT_DIR "outputs"]
set LOG_DIR    [file join $SCRIPT_DIR "logs"]

file mkdir $REPORT_DIR
file mkdir $OUTPUT_DIR
file mkdir $LOG_DIR

set DESIGN_NAME [env_or_default DESIGN_NAME "aes_synth_top"]

# Default library matches the teammate/lab environment. Override with:
#   make run LIB_FILE=/path/to/your.lib
set LIB_FILE [env_or_default LIB_FILE \
    "/tools/eda/pdks/cadence/gpdk045/gsclib045_all_v4.7/gsclib045/timing/slow_vdd1v2_basicCells.lib"]

set GENERIC_EFFORT [env_or_default GENERIC_EFFORT "medium"]
set MAP_EFFORT     [env_or_default MAP_EFFORT     "medium"]
set OPT_EFFORT     [env_or_default OPT_EFFORT     "high"]

# Constraint knobs exported by the Makefile. They are Tcl globals so the SDC
# can reuse them.
set CLOCK_PERIOD_NS      [env_or_default CLOCK_PERIOD_NS      "10.000"]
set CLOCK_UNCERTAINTY_NS [env_or_default CLOCK_UNCERTAINTY_NS "0.050"]
set IO_DELAY_FRAC        [env_or_default IO_DELAY_FRAC        "0.20"]
set INPUT_TRANSITION_NS  [env_or_default INPUT_TRANSITION_NS  "0.100"]
set OUTPUT_LOAD_PF       [env_or_default OUTPUT_LOAD_PF       "0.050"]

set SOURCE_LIST_FILE [file join $SCRIPT_DIR "rtl_sources.list"]
set SDC_FILE         [file join $SCRIPT_DIR "constraints.sdc"]

puts "======================================================================"
puts " AES-128 GENUS SYNTHESIS"
puts "======================================================================"
puts " DESIGN_NAME          = $DESIGN_NAME"
puts " PROJECT_ROOT         = $PROJECT_ROOT"
puts " LIB_FILE             = $LIB_FILE"
puts " CLOCK_PERIOD_NS      = $CLOCK_PERIOD_NS"
puts " CLOCK_UNCERTAINTY_NS = $CLOCK_UNCERTAINTY_NS"
puts " IO_DELAY_FRAC        = $IO_DELAY_FRAC"
puts " GENERIC_EFFORT       = $GENERIC_EFFORT"
puts " MAP_EFFORT           = $MAP_EFFORT"
puts " OPT_EFFORT           = $OPT_EFFORT"
puts "======================================================================"

# ---------------------------------------------------------------------
# Read and validate source list.
# ---------------------------------------------------------------------
if {![file exists $SOURCE_LIST_FILE]} {
    puts stderr "ERROR: Missing source list: $SOURCE_LIST_FILE"
    exit 2
}

set fp [open $SOURCE_LIST_FILE r]
set RTL_FILES [list]
set missing_sources 0

while {[gets $fp line] >= 0} {
    set line [string trim $line]

    if {$line eq ""} {
        continue
    }
    if {[string index $line 0] eq "#"} {
        continue
    }

    set src [file normalize [file join $PROJECT_ROOT $line]]
    if {![file exists $src]} {
        puts stderr "ERROR: Missing RTL source: $src"
        set missing_sources 1
    } else {
        lappend RTL_FILES $src
    }
}
close $fp

if {$missing_sources} {
    puts stderr "ERROR: One or more RTL source files are missing."
    exit 2
}

if {![file exists $LIB_FILE]} {
    puts stderr "ERROR: Timing library not found: $LIB_FILE"
    puts stderr "       Override it with: make run LIB_FILE=/path/to/library.lib"
    exit 2
}

if {![file exists $SDC_FILE]} {
    puts stderr "ERROR: Missing SDC file: $SDC_FILE"
    exit 2
}

# ---------------------------------------------------------------------
# Technology library.
# ---------------------------------------------------------------------
puts "INFO: Loading timing library..."
set_db init_lib_search_path [list [file dirname $LIB_FILE]]

if {[catch {read_libs $LIB_FILE} lib_err]} {
    puts stderr "ERROR: read_libs failed:"
    puts stderr $lib_err
    exit 3
}

# ---------------------------------------------------------------------
# RTL read / elaboration.
#
# Explicitly define SYNTHESIS so the simulation-only checks in aes_top.sv
# guarded by `ifndef SYNTHESIS are excluded from synthesis.
# ---------------------------------------------------------------------
puts "INFO: Reading [llength $RTL_FILES] SystemVerilog RTL files..."

if {[catch {read_hdl -sv -define SYNTHESIS=1 $RTL_FILES} rtl_err]} {
    puts stderr "ERROR: read_hdl failed:"
    puts stderr $rtl_err
    exit 4
}

puts "INFO: Elaborating top: $DESIGN_NAME"

if {[catch {elaborate $DESIGN_NAME} elab_err]} {
    puts stderr "ERROR: elaborate failed:"
    puts stderr $elab_err
    exit 5
}

# Keep an explicit unresolved-reference report.
catch {check_design -unresolved > [file join $REPORT_DIR "check_design_unresolved.rpt"]}

# ---------------------------------------------------------------------
# Timing constraints.
# ---------------------------------------------------------------------
puts "INFO: Reading constraints: $SDC_FILE"

if {[catch {read_sdc $SDC_FILE} sdc_err]} {
    puts stderr "ERROR: read_sdc failed:"
    puts stderr $sdc_err
    exit 6
}

# Available on modern Genus releases; keep it non-fatal for portability.
if {[llength [info commands check_timing_intent]] > 0} {
    catch {check_timing_intent -verbose > [file join $REPORT_DIR "timing_intent.rpt"]}
}

# ---------------------------------------------------------------------
# Synthesis effort.
# ---------------------------------------------------------------------
set_db syn_generic_effort $GENERIC_EFFORT
set_db syn_map_effort     $MAP_EFFORT
set_db syn_opt_effort     $OPT_EFFORT

puts "INFO: syn_generic..."
if {[catch {syn_generic} syn_gen_err]} {
    puts stderr "ERROR: syn_generic failed:"
    puts stderr $syn_gen_err
    exit 7
}

puts "INFO: syn_map..."
if {[catch {syn_map} syn_map_err]} {
    puts stderr "ERROR: syn_map failed:"
    puts stderr $syn_map_err
    exit 8
}

puts "INFO: syn_opt..."
if {[catch {syn_opt} syn_opt_err]} {
    puts stderr "ERROR: syn_opt failed:"
    puts stderr $syn_opt_err
    exit 9
}

# ---------------------------------------------------------------------
# Reports.
# ---------------------------------------------------------------------
puts "INFO: Generating reports..."

report_timing > [file join $REPORT_DIR "timing_post_synth.rpt"]
report_area   > [file join $REPORT_DIR "area_post_synth.rpt"]
report_power  > [file join $REPORT_DIR "power_post_synth.rpt"]

if {[llength [info commands report_qor]] > 0} {
    report_qor > [file join $REPORT_DIR "qor_post_synth.rpt"]
}

if {[llength [info commands report_gates]] > 0} {
    report_gates > [file join $REPORT_DIR "gates_post_synth.rpt"]
}

# ---------------------------------------------------------------------
# Outputs for GLS / Innovus / later analysis.
# ---------------------------------------------------------------------
puts "INFO: Writing mapped outputs..."

set NETLIST_FILE [file join $OUTPUT_DIR "${DESIGN_NAME}_netlist.v"]
set OUT_SDC_FILE [file join $OUTPUT_DIR "${DESIGN_NAME}_constrained.sdc"]
set DB_FILE      [file join $OUTPUT_DIR "${DESIGN_NAME}.db"]

write_hdl -mapped > $NETLIST_FILE
write_sdc         > $OUT_SDC_FILE
write_db -to_file $DB_FILE

# SDF is useful for later gate-level timing simulation. Keep the command
# optional because exact available switches vary by Genus release.
if {[llength [info commands write_sdf]] > 0} {
    set SDF_FILE [file join $OUTPUT_DIR "${DESIGN_NAME}_post_synth.sdf"]
    if {[catch {write_sdf > $SDF_FILE} sdf_err]} {
        puts "WARNING: Could not write SDF: $sdf_err"
    }
}

puts "======================================================================"
puts " SYNTHESIS SUCCESS"
puts " Top     : $DESIGN_NAME"
puts " Reports : $REPORT_DIR"
puts " Outputs : $OUTPUT_DIR"
puts "======================================================================"

exit 0
