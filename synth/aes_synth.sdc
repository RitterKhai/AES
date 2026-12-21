# Constraints for aes_synth_top, configuration ENCRYPT / 128-bit key
# (synth/aes_defines.vh). Latency of that core is 11 cycles.
#
# Apply after the target library is loaded. Delay numbers are in library
# time units, which are nanoseconds for a typical .db.

set aes_clk_period 10.0
set aes_clk_uncertainty 0.050
set aes_io_delay [expr {$aes_clk_period * 0.40}]
set aes_input_transition 0.100
set aes_output_load 0.050

# Functional testbench period. Stage 0 contains the whole key schedule in
# one combinational cloud, so this period is a starting point. Raise
# aes_clk_period if setup fails there, then re-source this file.
create_clock -name clk -period $aes_clk_period [get_ports clk]
set_clock_uncertainty $aes_clk_uncertainty [get_clocks clk]

set aes_data_inputs [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
set_input_delay  $aes_io_delay -clock clk $aes_data_inputs
set_output_delay $aes_io_delay -clock clk [all_outputs]
set_input_transition $aes_input_transition $aes_data_inputs
set_load $aes_output_load [all_outputs]

# rst_n is an asynchronous active-low reset, and the design has no reset
# synchronizer. Do not time the reset tree as data. Release rst_n away
# from the rising edge of clk.
set_false_path -from [get_ports rst_n]

# in_ready is combinational in out_ready:
#   in_ready = ~(out_valid & ~out_ready)
# out_valid is registered, so the only input-to-output path is out_ready
# to in_ready. The input and output delays above leave 20% of the period
# for that gate.
