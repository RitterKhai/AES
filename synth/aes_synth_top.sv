// -----------------------------------------------------------------------------
// Synthesis wrapper for the verified AES-128 runtime encrypt/decrypt top.
//
// This wrapper intentionally adds no functional logic.
// It preserves the current verified DUT interface, including the echo outputs,
// which is useful for gate-level simulation and RTL-vs-netlist comparison.
// -----------------------------------------------------------------------------

module aes_synth_top (
    input  logic         clk,
    input  logic         rst_n,

    input  logic         in_valid,
    output logic         in_ready,
    input  logic [127:0] in_data,
    input  logic [127:0] in_key,
    input  logic         in_decrypt,

    output logic         out_valid,
    input  logic         out_ready,
    output logic [127:0] out_data,
    output logic [127:0] out_echo_data,
    output logic [127:0] out_echo_key
);

    aes_top u_aes (
        .clk           (clk),
        .rst_n         (rst_n),
        .in_valid      (in_valid),
        .in_ready      (in_ready),
        .in_data       (in_data),
        .in_key        (in_key),
        .in_decrypt    (in_decrypt),
        .out_valid     (out_valid),
        .out_ready     (out_ready),
        .out_data      (out_data),
        .out_echo_data (out_echo_data),
        .out_echo_key  (out_echo_key)
    );

endmodule
