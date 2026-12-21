# =============================================================================
# AES-128 combined runtime encrypt/decrypt synthesis constraints
#
# IMPORTANT:
# These are synthesis starting constraints, not final signoff constraints.
# Override the variables from the environment/Makefile when the real system
# interface timing budget is known.
# =============================================================================

if {![info exists CLOCK_PERIOD_NS]}       { set CLOCK_PERIOD_NS       10.000 }
if {![info exists CLOCK_UNCERTAINTY_NS]}  { set CLOCK_UNCERTAINTY_NS   0.050 }
if {![info exists IO_DELAY_FRAC]}          { set IO_DELAY_FRAC           0.20 }
if {![info exists INPUT_TRANSITION_NS]}    { set INPUT_TRANSITION_NS     0.100 }
if {![info exists OUTPUT_LOAD_PF]}         { set OUTPUT_LOAD_PF          0.050 }

set IO_DELAY_NS [expr {$CLOCK_PERIOD_NS * $IO_DELAY_FRAC}]

# Main functional clock.
create_clock -name clk -period $CLOCK_PERIOD_NS [get_ports clk]
set_clock_uncertainty $CLOCK_UNCERTAINTY_NS [get_clocks clk]

# All functional inputs except clock/reset are synchronous to clk in the
# current block-level model. This includes:
#   in_valid, in_data, in_key, in_decrypt, out_ready
set DATA_INPUTS [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]

set_input_delay  $IO_DELAY_NS -clock clk $DATA_INPUTS
set_output_delay $IO_DELAY_NS -clock clk [all_outputs]

set_input_transition $INPUT_TRANSITION_NS $DATA_INPUTS
set_load $OUTPUT_LOAD_PF [all_outputs]

# rst_n is an asynchronous active-low reset for the valid/control pipeline.
# Do not treat the asynchronous reset tree as a normal data path during this
# pre-CTS logic-synthesis run.
#
# For final ASIC signoff, reset release/recovery-removal/RDC behavior must be
# handled by the reset architecture and signoff STA methodology.
set_false_path -from [get_ports rst_n]
