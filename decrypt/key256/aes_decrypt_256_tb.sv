// ---------------------------------------------------------------------------
// Self-checking testbench for aes_decrypt_256 (clocked, valid/ready streaming).
//
// Oracle: verif/aes_ref_pkg.sv (behavioural AES model with an algebraically
// generated S-box), running FIPS-197 Alg. 3 InvCipher -- the same straightforward
// inverse the RTL implements, so the exposed round states line up one-for-one.
//
// Every in-flight transaction is checked every cycle: the plaintext, all 14
// round keys and all 14 intermediate round states, via hierarchical references
// into the core's internal rnd_pipe/rk_pipe/valid_pipe arrays, one level
// below the aes_top wrapper at dut.g_core.u_core -- see
// verif/tb_common.svh for the shared streaming driver + shadow-pipeline checker.
//
// Skips the "pinned literal intermediate values" phase the smaller-key variants
// carry -- exact intermediate constants for this key size were not available to
// pin against, and the push_xact/model-based check already covers every round
// and round key for every vector.
//
// Build and run with verif/run.sh, or by hand. Note that ALL six variant
// directories have to be on the command line, not just this one: the whitebox
// path dut.g_core.u_core resolves against the LAST arm of aes_top's
// case-generate, so aes_decrypt_256 must be present even in an encrypt build.
//   $ verilator --binary -CFLAGS -O2 +incdir+verif \
//       --top-module aes_decrypt_256_tb verif/aes_ref_pkg.sv aes_top.sv \
//       $(ls encrypt/key*/*.sv decrypt/key*/*.sv | grep -v '_tb\.sv$') \
//       decrypt/key256/aes_decrypt_256_tb.sv
//   $ ./obj_dir/Vaes_decrypt_256_tb +NRAND=200000
// ---------------------------------------------------------------------------

module aes_decrypt_256_tb;

  import aes_ref_pkg::*;

  localparam int    KEYW = 256;
  localparam int    NR   = 14;
  localparam string NAME = "decrypt/key256 (aes_decrypt_256)";

  logic            clk, rst_n;
  logic            in_valid;
  wire             in_ready;
  logic [KEYW-1:0] in_key;
  logic [127:0]    in_data;
  wire             out_valid;
  logic            out_ready;
  wire  [127:0]    out_data;
  wire  [127:0]    out_echo_data;
  wire  [KEYW-1:0] out_echo_key;

  // The DUT is the parameterized wrapper, not the core directly, so the
  // wrapper's selection logic and port mapping are covered by this whole
  // regression rather than needing a separate testbench of their own.
  aes_top #(.MODE("DECRYPT"), .KEY_BITS(KEYW)) dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .in_valid     (in_valid),      .in_ready (in_ready),
    .in_data      (in_data),       .in_key   (in_key),
    .out_valid    (out_valid),     .out_ready(out_ready),
    .out_data     (out_data),
    .out_echo_data(out_echo_data), .out_echo_key(out_echo_key)
  );

`define TB_DECRYPT
`include "tb_common.svh"
`undef TB_DECRYPT

  int unsigned mark;
  logic [KEYW-1:0] k;
  logic [127:0]    b;
  logic [63:0]     r;

  localparam logic [KEYW-1:0] K38A =
      256'h603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4;

  initial begin
    void'($value$plusargs("NRAND=%d", nrand));
    $display("=== %s : KEYW=%0d Nr=%0d ===", NAME, KEYW, NR);
    do_reset();

    // ---- 1. known-answer tests, full throughput -------------------------
    mark = errors;
    bp_enable = 1'b0;
    push_xact(K38A, 128'hf3eed1bdb5d2a03c064b5a7e3db181f8, "[NIST SP800-38A ct=f3eed1bd...]");
    push_xact(K38A, 128'h591ccb10d410ed26dc5ba74a31362870, "[NIST SP800-38A ct=591ccb10...]");
    push_xact(K38A, 128'hb6ed21b99ca6f4f9f153e7b1beafed1d, "[NIST SP800-38A ct=b6ed21b9...]");
    push_xact(K38A, 128'h23304b7a39f9f3ff067d8d8f9e24ecc7, "[NIST SP800-38A ct=23304b7a...]");
    wait_drain();
    report_section("directed KATs (NIST SP800-38A)", mark);

    // ---- 1b. FIPS-197 Appendix A.3 key schedule, pinned literal ----------
    mark = errors;
    begin
      xact_t           pin;
      logic [KEYW-1:0] pin_key;
      logic [127:0]    pin_ct;
      pin_key = K38A;
      pin_ct  = 128'd0;
      pin.rk  = key_expand(256'(pin_key), KEYW);
      ref_decrypt(256'(pin_key), KEYW, pin_ct, pin.rnd, pin.result);
      pin.rk[1]  = 128'h1f352c073b6108d72d9810a30914dff4;   // FIPS-197 App.A.3
      pin.rk[14] = 128'hfe4890d1e6188d0b046df344706c631e;
      pin.ctx    = "[FIPS-197 App.A.3 pinned]";
      push_xact_raw(pin_key, pin_ct, pin, pin.ctx);
    end
    wait_drain();
    report_section("FIPS-197 App.A.3 key schedule", mark);

    // ---- 2. corner cases and single-bit walks, backpressure -------------
    mark = errors;
    bp_enable = 1'b1;
    push_xact({KEYW{1'b0}}, 128'd0,      "[corner all-zero]");
    push_xact({KEYW{1'b1}}, {128{1'b1}}, "[corner all-ones]");
    push_xact({KEYW{1'b0}}, {128{1'b1}}, "[corner key0-data-ff]");
    push_xact({KEYW{1'b1}}, 128'd0,      "[corner keyff-data0]");
    for (int i = 0; i < KEYW; i++) begin
      k = {KEYW{1'b0}}; k[KEYW-1-i] = 1'b1;
      push_xact(k, 128'd0, $sformatf("[keybit %0d]", i));
    end
    for (int i = 0; i < 128; i++) begin
      b = 128'd0; b[127-i] = 1'b1;
      push_xact({KEYW{1'b0}}, b, $sformatf("[databit %0d]", i));
    end
    wait_drain();
    report_section("corner + single-bit-walk vectors", mark);

    // ---- 3. randomized, full throughput (many different keys in flight) ----
    mark = errors;
    bp_enable = 1'b0;
    for (int unsigned n = 0; n < nrand; n++) begin
      for (int i = 0; i < KEYW/8; i += 8) begin
        r = rnd64();
        for (int j = 0; j < 8; j++) k[KEYW-1-8*(i+j) -: 8] = r[8*j +: 8];
      end
      for (int i = 0; i < 16; i += 8) begin
        r = rnd64();
        for (int j = 0; j < 8; j++) b[127-8*(i+j) -: 8] = r[8*j +: 8];
      end
      push_xact(k, b, $sformatf("[rand n=%0d key=%064h blk=%032h]", n, k, b));
      if (errors > MAX_REPORT) break;
    end
    wait_drain();
    report_section($sformatf("randomized vectors (%0d)", nrand), mark);

    finish_up(NAME);
  end

endmodule
