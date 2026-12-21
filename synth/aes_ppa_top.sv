// -----------------------------------------------------------------------------
// Optional PPA-oriented synthesis wrapper.
//
// Use this top only if out_echo_data/out_echo_key are verification/debug signals
// and are NOT part of the final product interface. Leaving them internal allows
// synthesis to remove unused echo-only logic/registers where possible.
//
// Functional AES behavior remains:
//   in_decrypt = 0 -> encrypt
//   in_decrypt = 1 -> decrypt
// -----------------------------------------------------------------------------

module aes_ppa_top (
    input  logic         clk,
    input  logic         rst_n,

    input  logic         in_valid,
    output logic         in_ready,
    input  logic [127:0] in_data,
    input  logic [127:0] in_key,
    input  logic         in_decrypt,

    output logic         out_valid,
    input  logic         out_ready,
    output logic [127:0] out_data
);

    logic [127:0] unused_echo_data;
    logic [127:0] unused_echo_key;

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
        .out_echo_data (unused_echo_data),
        .out_echo_key  (unused_echo_key)
    );

endmodule
