// -----------------------------------------------------------------------------
// AES-128 combined encrypt/decrypt top
//
// Runtime operation select:
//   in_decrypt = 1'b0 -> AES-128 encryption
//   in_decrypt = 1'b1 -> AES-128 decryption
//
// The existing encryption and decryption cores are kept unchanged.
// Both cores receive the same accepted transaction and remain aligned.
// The pipelined in_decrypt bit selects the matching output.
//
// This wrapper is intentionally AES-128 only.
// -----------------------------------------------------------------------------

module aes_top (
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

    localparam int NR = 10;

    logic enc_in_ready;
    logic dec_in_ready;
    logic core_in_valid;

    logic         enc_out_valid;
    logic [127:0] enc_out_data;
    logic [127:0] enc_echo_data;
    logic [127:0] enc_echo_key;

    logic         dec_out_valid;
    logic [127:0] dec_out_data;
    logic [127:0] dec_echo_data;
    logic [127:0] dec_echo_key;

    // Both cores must be able to advance before the wrapper accepts input.
    assign in_ready      = enc_in_ready & dec_in_ready;
    assign core_in_valid = in_valid & in_ready;

    // -------------------------------------------------------------------------
    // AES-128 encryption core
    // -------------------------------------------------------------------------
    aes_encrypt_128 u_encrypt (
        .clk           (clk),
        .rst_n         (rst_n),
        .in_valid      (core_in_valid),
        .in_ready      (enc_in_ready),
        .in_data       (in_data),
        .in_key        (in_key),
        .out_valid     (enc_out_valid),
        .out_ready     (out_ready),
        .out_data      (enc_out_data),
        .out_echo_data (enc_echo_data),
        .out_echo_key  (enc_echo_key)
    );

    // -------------------------------------------------------------------------
    // AES-128 decryption core
    // -------------------------------------------------------------------------
    aes_decrypt_128 u_decrypt (
        .clk           (clk),
        .rst_n         (rst_n),
        .in_valid      (core_in_valid),
        .in_ready      (dec_in_ready),
        .in_data       (in_data),
        .in_key        (in_key),
        .out_valid     (dec_out_valid),
        .out_ready     (out_ready),
        .out_data      (dec_out_data),
        .out_echo_data (dec_echo_data),
        .out_echo_key  (dec_echo_key)
    );

    // -------------------------------------------------------------------------
    // Pipeline operation mode with the transaction.
    //
    // Both original AES-128 cores have ten pipeline stages after stage 0.
    // The mode pipeline stalls whenever the cores stall because in_ready drops.
    // -------------------------------------------------------------------------
    logic mode_pipe [0:NR];
    integer i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i <= NR; i = i + 1)
                mode_pipe[i] <= 1'b0;
        end
        else if (in_ready) begin
            mode_pipe[0] <= in_decrypt;
            for (i = 1; i <= NR; i = i + 1)
                mode_pipe[i] <= mode_pipe[i-1];
        end
    end

    // -------------------------------------------------------------------------
    // Select output from the operation associated with this pipeline entry.
    // -------------------------------------------------------------------------
    always_comb begin
        if (mode_pipe[NR]) begin
            out_valid     = dec_out_valid;
            out_data      = dec_out_data;
            out_echo_data = dec_echo_data;
            out_echo_key  = dec_echo_key;
        end
        else begin
            out_valid     = enc_out_valid;
            out_data      = enc_out_data;
            out_echo_data = enc_echo_data;
            out_echo_key  = enc_echo_key;
        end
    end

`ifndef SYNTHESIS
    // Both cores receive the same valid stream and share out_ready, therefore
    // their streaming control should remain aligned.
    always_ff @(posedge clk) begin
        if (rst_n) begin
            if (enc_in_ready !== dec_in_ready)
                $error("aes_top: encrypt/decrypt in_ready lost alignment");

            if (enc_out_valid !== dec_out_valid)
                $error("aes_top: encrypt/decrypt out_valid lost alignment");
        end
    end
`endif

endmodule
