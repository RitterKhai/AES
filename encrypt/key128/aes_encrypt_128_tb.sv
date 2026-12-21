// ---------------------------------------------------------------------------
// Self-checking testbench for aes_encrypt_128 (clocked, valid/ready streaming).
//
// Oracle: verif/aes_ref_pkg.sv (behavioural AES model with an algebraically
// generated S-box).  The directed vectors additionally pin the RTL against the
// literal ciphertexts printed in AES_Core_All.md and FIPS-197 Appendix B, so a
// bug shared by the model and the DUT still cannot pass silently.
//
// Every in-flight transaction is checked every cycle: the ciphertext, all 10
// round keys and all 10 intermediate round states, via hierarchical references
// into the core's internal rnd_pipe/rk_pipe/valid_pipe arrays, one level
// below the aes_top wrapper at dut.g_core.u_core -- see
// verif/tb_common.svh for the shared streaming driver + shadow-pipeline checker.
//
// Build and run with verif/run.sh, or by hand. Note that ALL six variant
// directories have to be on the command line, not just this one: the whitebox
// path dut.g_core.u_core resolves against the LAST arm of aes_top's
// case-generate, so aes_decrypt_256 must be present even in an encrypt build.
//   $ verilator --binary -CFLAGS -O2 +incdir+verif \
//       --top-module aes_encrypt_128_tb verif/aes_ref_pkg.sv aes_top.sv \
//       $(ls encrypt/key*/*.sv decrypt/key*/*.sv | grep -v '_tb\.sv$') \
//       encrypt/key128/aes_encrypt_128_tb.sv
//   $ ./obj_dir/Vaes_encrypt_128_tb +NRAND=200000
// ---------------------------------------------------------------------------

module aes_encrypt_128_tb;

  import aes_ref_pkg::*;

  localparam int    KEYW = 128;
  localparam int    NR   = 10;
  localparam string NAME = "encrypt/key128 (aes_encrypt_128)";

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
  aes_top #(.MODE("ENCRYPT"), .KEY_BITS(KEYW)) dut (
    .clk          (clk),
    .rst_n        (rst_n),
    .in_valid     (in_valid),      .in_ready (in_ready),
    .in_data      (in_data),       .in_key   (in_key),
    .out_valid    (out_valid),     .out_ready(out_ready),
    .out_data     (out_data),
    .out_echo_data(out_echo_data), .out_echo_key(out_echo_key)
  );

`include "tb_common.svh"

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
    push_xact(128'h2b7e151628aed2a6abf7158809cf4f3c,
              128'h6bc1bee22e409f96e93d7e117393172a, "[AES_Core_All pt=6bc1bee2...]");
    push_xact(128'h2b7e151628aed2a6abf7158809cf4f3c,
              128'hae2d8a571e03ac9c9eb76fac45af8e51, "[AES_Core_All pt=ae2d8a57...]");
    push_xact(128'h2b7e151628aed2a6abf7158809cf4f3c,
              128'h30c81c46a35ce411e5fbc1191a0a52ef, "[AES_Core_All pt=30c81c46...]");
    push_xact(128'h2b7e151628aed2a6abf7158809cf4f3c,
              128'hf69f2445df4f9b17ad2b417be66c3710, "[AES_Core_All pt=f69f2445...]");
    push_xact(128'h2b7e151628aed2a6abf7158809cf4f3c,
              128'h3243f6a8885a308d313198a2e0370734, "[FIPS-197 App.B pt=3243f6a8...]");
    wait_drain();
    report_section("directed KATs (AES_Core_All / FIPS-197)", mark);

    // ---- 1b. FIPS-197 Appendix A.1 / B intermediate values, pinned literal ----
    mark = errors;
    begin
      xact_t        pin;
      logic [127:0] pin_key, pin_pt;
      pin_key = 128'h2b7e151628aed2a6abf7158809cf4f3c;
      pin_pt  = 128'h3243f6a8885a308d313198a2e0370734;
      pin.rk  = key_expand(256'(pin_key), KEYW);
      ref_encrypt(256'(pin_key), KEYW, pin_pt, pin.rnd, pin.result);
      pin.rk[1]  = 128'ha0fafe1788542cb123a339392a6c7605;   // FIPS-197 App.A.1
      pin.rk[10] = 128'hd014f9a8c9ee2589e13f0cc8b6630ca6;
      // App. B prints the state row-major; these are the columns read downwards.
      pin.rnd[0] = 128'h193de3bea0f4e22b9ac68d2ae9f84808;
      pin.rnd[1] = 128'ha49c7ff2689f352b6b5bea43026a5049;
      pin.rnd[9] = 128'heb40f21e592e38848ba113e71bc342d2;
      pin.ctx    = "[FIPS-197 App.A.1/App.B pinned]";
      push_xact_raw(pin_key, pin_pt, pin, pin.ctx);
    end
    wait_drain();
    report_section("FIPS-197 App.A/B intermediate values", mark);

    // ---- 2. corner cases and single-bit walks, sparse input + backpressure ----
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
      push_xact(k, b, $sformatf("[rand n=%0d key=%032h blk=%032h]", n, k, b));
      if (errors > MAX_REPORT) break;
    end
    wait_drain();
    report_section($sformatf("randomized vectors (%0d)", nrand), mark);

    finish_up(NAME);
  end

endmodule
