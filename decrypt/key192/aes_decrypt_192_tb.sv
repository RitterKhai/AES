// ---------------------------------------------------------------------------
// Self-checking testbench for aes_decrypt_192 (clocked, valid/ready streaming).
//
// Oracle: verif/aes_ref_pkg.sv (behavioural AES model with an algebraically
// generated S-box), running FIPS-197 Alg. 3 InvCipher -- the same straightforward
// inverse the RTL implements, so the exposed round states line up one-for-one.
// The directed vectors additionally pin the RTL against the literal ciphertexts
// from NIST SP 800-38A (192-bit key), so a bug shared by the model and the DUT
// still cannot pass silently.
//
// Every in-flight transaction is checked every cycle: the plaintext, all 12
// round keys and all 12 intermediate round states, via hierarchical references
// into the core's internal rnd_pipe/rk_pipe/valid_pipe arrays, one level
// below the aes_top wrapper at dut.g_core.u_core -- see
// verif/tb_common.svh for the shared streaming driver + shadow-pipeline checker.
//
// Build and run with verif/run.sh, or by hand. Note that ALL six variant
// directories have to be on the command line, not just this one: the whitebox
// path dut.g_core.u_core resolves against the LAST arm of aes_top's
// case-generate, so aes_decrypt_256 must be present even in an encrypt build.
//   $ verilator --binary -CFLAGS -O2 +incdir+verif \
//       --top-module aes_decrypt_192_tb verif/aes_ref_pkg.sv aes_top.sv \
//       $(ls encrypt/key*/*.sv decrypt/key*/*.sv | grep -v '_tb\.sv$') \
//       decrypt/key192/aes_decrypt_192_tb.sv
//   $ ./obj_dir/Vaes_decrypt_192_tb +NRAND=200000
// ---------------------------------------------------------------------------

module aes_decrypt_192_tb;

  import aes_ref_pkg::*;

  localparam int    KEYW = 192;
  localparam int    NR   = 12;
  localparam string NAME = "decrypt/key192 (aes_decrypt_192)";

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

  initial begin
    void'($value$plusargs("NRAND=%d", nrand));
    $display("=== %s : KEYW=%0d Nr=%0d ===", NAME, KEYW, NR);
    do_reset();

    // ---- 1. known-answer tests, full throughput -------------------------
    mark = errors;
    bp_enable = 1'b0;
    push_xact(192'h8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b,
              128'hbd334f1d6e45f25ff712a214571fa5cc, "[NIST SP800-38A ct=bd334f1d...]");
    push_xact(192'h8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b,
              128'h974104846d0ad3ad7734ecb3ecee4eef, "[NIST SP800-38A ct=97410484...]");
    push_xact(192'h8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b,
              128'hef7afd2270e2e60adce0ba2face6444e, "[NIST SP800-38A ct=ef7afd22...]");
    push_xact(192'h8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b,
              128'h9a4b41ba738d6c72fb16691603c18e0e, "[NIST SP800-38A ct=9a4b41ba...]");
    wait_drain();
    report_section("directed KATs (NIST SP800-38A)", mark);

    // ---- 1b. FIPS-197 Appendix A.2 key schedule, pinned literal ----------
    mark = errors;
    begin
      xact_t           pin;
      logic [KEYW-1:0] pin_key;
      logic [127:0]    pin_ct;
      pin_key = 192'h8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b;
      pin_ct  = 128'd0;
      pin.rk  = key_expand(256'(pin_key), KEYW);
      ref_decrypt(256'(pin_key), KEYW, pin_ct, pin.rnd, pin.result);
      pin.rk[1]  = 128'h62f8ead2522c6b7bfe0c91f72402f5a5;   // FIPS-197 App.A.2
      pin.rk[12] = 128'he98ba06f448c773c8ecc720401002202;
      pin.ctx    = "[FIPS-197 App.A.2 pinned]";
      push_xact_raw(pin_key, pin_ct, pin, pin.ctx);
    end
    wait_drain();
    report_section("FIPS-197 App.A.2 key schedule", mark);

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
      push_xact(k, b, $sformatf("[rand n=%0d key=%048h blk=%032h]", n, k, b));
      if (errors > MAX_REPORT) break;
    end
    wait_drain();
    report_section($sformatf("randomized vectors (%0d)", nrand), mark);

    finish_up(NAME);
  end

endmodule
