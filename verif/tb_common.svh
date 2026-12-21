// ---------------------------------------------------------------------------
// Scoreboard + stimulus helpers, `include`d inside each AES testbench module.
// Requires +incdir+<repo>/verif
// ---------------------------------------------------------------------------

  int unsigned checks     = 0;
  int unsigned errors     = 0;
  int unsigned nrand      = 2000;
  localparam int unsigned MAX_REPORT = 12;

  // Declare before do_reset(), which references these controls (VCS).
  bit          bp_enable;
  int unsigned bp_ctr;

  // `!==` rather than `!=` so an X or Z on any DUT output is also a failure.
  task automatic expect128(input string what, input logic [127:0] got,
                           input logic [127:0] exp, input string ctx);
    checks++;
    if (got !== exp) begin
      errors++;
      if (errors <= MAX_REPORT)
        $display("  MISMATCH %-9s %s\n     rtl = %032h\n     ref = %032h", what, ctx, got, exp);
      else if (errors == MAX_REPORT + 1)
        $display("  ... further mismatches suppressed");
    end
  endtask

  // Same as expect128 but for the KEYW-wide echoed-key output (128/192/256
  // bits depending on variant, not always 128).
  task automatic expect_key(input string what, input logic [KEYW-1:0] got,
                            input logic [KEYW-1:0] exp, input string ctx);
    checks++;
    if (got !== exp) begin
      errors++;
      if (errors <= MAX_REPORT)
        $display("  MISMATCH %-9s %s\n     rtl = %0h\n     ref = %0h", what, ctx, got, exp);
      else if (errors == MAX_REPORT + 1)
        $display("  ... further mismatches suppressed");
    end
  endtask

  task automatic report_section(input string name, input int unsigned err_before);
    $display("  %-40s %s", name, (errors == err_before) ? "PASS" : "FAIL");
  endtask

  task automatic finish_up(input string name);
    $display("--- %s: %0d checks, %0d mismatches ---", name, checks, errors);
    $display("");
    if (errors != 0) $fatal(1, "%s FAILED", name);
    $finish;
  endtask

  // xorshift64* -- deterministic and identical to the C++ harness in verif/cpp,
  // so both testbenches exercise exactly the same random vectors.
  logic [63:0] rng_state = 64'h9E3779B97F4A7C15;
  function automatic logic [63:0] rnd64();
    rng_state ^= rng_state >> 12;
    rng_state ^= rng_state << 25;
    rng_state ^= rng_state >> 27;
    return rng_state * 64'd2685821657736338717;
  endfunction

  // ---------------------------------------------------------------------------
  // Clocked streaming interface: scoreboard + whitebox per-stage pipeline check.
  //
  // Requires, declared in the including TB module before this `include`:
  //   logic clk, rst_n;
  //   logic in_valid; wire in_ready; logic [KEYW-1:0] in_key; logic [127:0] in_data;
  //   wire  out_valid; logic out_ready; wire [127:0] out_data;
  //   wire [127:0] out_echo_data; wire [KEYW-1:0] out_echo_key;  -- the
  //     pipelined-through copies of the original in_data/in_key, valid
  //     alongside out_data.
  //   an aes_top instance named `dut`. All six configurations share one port
  //     list, so nothing here is variant-specific any more; the only remaining
  //     knob is `define TB_DECRYPT before the include, for decrypt testbenches
  //     only, which picks ref_decrypt over ref_encrypt as the oracle.
  //
  // Whitebox checks reach the selected core one generate level below the
  // wrapper, at dut.g_core.u_core -- a path that is identical for every
  // configuration by construction, since every arm of aes_top's case-generate
  // names its block g_core and its instance u_core. Its (non-port) pipe_en,
  // valid_pipe[0:NR], rnd_pipe[0:NR], rk_pipe[0:NR-1], datain_pipe[0:NR] and
  // key_pipe[0:NR] are what the shadow pipeline below is checked against.
  // ---------------------------------------------------------------------------

  // Path to the core inside the aes_top wrapper. `undef'd at the end of this
  // file so it cannot leak into the including testbench.
  `define CORE dut.g_core.u_core

  localparam time CLK_PERIOD = 10ns;
  initial clk = 1'b0;
  always #(CLK_PERIOD/2) clk = ~clk;

  // Optional waveform dump -- `verif/run.sh --vcd`, which builds with
  // +define+AES_VCD and --trace-vcd and passes the output path in +VCD=<file>.
  // Guarded so a normal regression build is byte-for-byte what it was before.
  // $dumpvars with no arguments dumps everything, which is the point: the whole
  // shadow pipeline sits next to the core's rnd_pipe/rk_pipe it is checking.
`ifdef AES_VCD
  initial begin
    string vcd_path;
    if (!$value$plusargs("VCD=%s", vcd_path)) vcd_path = "dump.vcd";
    $dumpfile(vcd_path);
    $dumpvars();
  end
`endif

  task automatic note_error(input string msg);
    errors++;
    if (errors <= MAX_REPORT) $display("  MISMATCH %s", msg);
    else if (errors == MAX_REPORT + 1) $display("  ... further mismatches suppressed");
  endtask

  task automatic do_reset();
    rst_n     = 1'b0;
    in_valid  = 1'b0;
    out_ready = 1'b0;
    bp_enable = 1'b0;
    in_key    = 'x;
    in_data   = 'x;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
  endtask

  // one accepted transaction's full expected trace: every round key, every
  // round state, the final result, and the original input data/key (which the
  // DUT now also echoes back out alongside the result), from the reference
  // model. orig_data/orig_key are filled in by push_xact_raw itself from its
  // own k/blk arguments (see there), not by the caller.
  typedef struct {
    rndarr_t         rk;
    rndarr_t         rnd;
    logic [127:0]    result;
    logic [127:0]    orig_data;
    logic [KEYW-1:0] orig_key;
    string           ctx;
  } xact_t;

  xact_t bbq [$];   // blackbox scoreboard: push on accept, pop on out handshake

  // Whitebox shadow pipeline, mirrors the core's rnd_pipe/rk_pipe one stage at a
  // time. Four flat arrays (xact_t's fields, split out) rather than one
  // array-of-xact_t: Verilator does not support a non-blocking assignment to a
  // compound (struct) array element from inside a clocked always block
  // (BLKLOOPINIT) -- these are all plain array-of-array element types instead.
  // shadow_rnd[stage] and shadow_rk[stage] each still carry the *whole*
  // per-transaction rndarr_t as it shifts unchanged from stage to stage, so the
  // check at stage i can pull out entry [i] -- see push_xact_raw / the checker
  // below.
  //
  // Validity is read straight from the core's valid_pipe[], not tracked separately
  // here: shadow_*[i] is only ever consulted when valid_pipe[i] says stage i is
  // occupied, so a stale/garbage entry between real writes is harmless -- avoids
  // keeping a second, independently-updated copy of the DUT's own valid bits that
  // could drift out of sync with it.
  // shadow_indata/shadow_key mirror the DUT's own datain_pipe/key_pipe -- the
  // original input data and key, carried unchanged through every stage purely
  // so they're available alongside the result once the transaction completes.
  logic [127:0]    shadow_result [0:NR];
  rndarr_t         shadow_rnd    [0:NR];
  rndarr_t         shadow_rk     [0:NR];
  logic [127:0]    shadow_indata [0:NR];
  logic [KEYW-1:0] shadow_key    [0:NR];
  // VCS rejects NBA updates to dynamic strings; packed text preserves the
  // same edge scheduling and converts to string at the diagnostic call sites.
  typedef logic [2047:0] context_t;
  context_t        shadow_ctx    [0:NR];

  task automatic pop_and_check_result();
    xact_t x;
    x = bbq.pop_front();
    expect128("result", out_data, x.result, x.ctx);
    expect128("indata", out_echo_data, x.orig_data, x.ctx);
    expect_key("key", out_echo_key, x.orig_key, x.ctx);
  endtask

  // bp_enable=0 -> out_ready held high (max throughput); bp_enable=1 -> a fixed
  // 2-of-3-cycles pattern, enough to exercise the global stall. Generated inside
  // the same always block as the pop/check/shift below (not a separate process)
  // -- see that block's header comment for why.

  // Offer a fully-formed transaction on the input handshake (used directly by
  // the FIPS-197 literal-pin checks below) and block until the DUT accepts it.
  //
  // This task is the sole writer of shadow_*[0]: it inserts the transaction
  // there itself, in the same process/edge where IT (the only authority on
  // in_valid/in_ready, since it drives one and awaits the other) detects
  // acceptance. The general shadow-pipeline shifter below only ever shifts
  // shadow_*[1..NR] and never re-derives "was this accepted" from
  // in_valid/in_ready independently -- two processes racing to observe the same
  // handshake signals at the same edge is exactly what caused non-reproducible
  // mismatches here before this was split out.
  //
  // Deliberately does NOT deassert in_valid after acceptance -- Verilator 5.050
  // has a scheduling bug (confirmed against a minimal reproduction, unrelated to
  // this design) where a signal assigned two different values within one
  // `@(posedge clk)`-containing loop body -- e.g. in_valid <= 1 then later
  // <= 0, with the loop then wrapping back to <= 1 -- stops being visible to
  // OTHER always blocks after the loop's first iteration, even though the
  // driving process's own view of it looks correct. A signal that only ever
  // takes a new value each iteration (key, the shadow_* writes, in_valid held
  // at a constant 1 across a whole burst) is unaffected. So: callers that want
  // to offer several transactions back to back leave in_valid asserted
  // continuously across all of them (perfectly legal valid/ready streaming
  // behaviour) and call end_offers() once, itself outside any loop, when the
  // burst is over.
  //
  // Reads in_ready via $sampled() rather than a plain reference -- under real
  // backpressure (out_ready toggling) a plain read of in_ready here could
  // observe a value one edge stale/early relative to what the DUT itself used
  // that same edge (another facet of the same Verilator 5.050 scheduling
  // issue), which showed up as the shadow pipeline lagging the DUT by exactly
  // one transaction whenever a stall coincided with an acceptance. $sampled()
  // is the standard SystemVerilog idiom for a race-free read of a value as of
  // the start of the current time step and reliably sidesteps it.
  task automatic push_xact_raw(input logic [KEYW-1:0] k, input logic [127:0] blk,
                                input xact_t x, input string ctx);
    x.orig_data = blk;
    x.orig_key  = k;
    in_key   <= k;
    in_data  <= blk;
    in_valid <= 1'b1;
    @(posedge clk);
    while (!$sampled(in_ready)) @(posedge clk);
    shadow_result[0] <= x.result;
    shadow_rnd[0]    <= x.rnd;
    shadow_rk[0]     <= x.rk;
    shadow_indata[0] <= x.orig_data;
    shadow_key[0]    <= x.orig_key;
    shadow_ctx[0]    <= context_t'(x.ctx);
    bbq.push_back(x);
  endtask

  // End a burst of back-to-back push_xact/push_xact_raw calls -- see above.
  // Must be called from outside any loop (a single, one-shot deassertion).
  task automatic end_offers();
    in_valid <= 1'b0;
    in_key   <= 'x;
    in_data  <= 'x;
  endtask

  // Compute the expected trace from the reference model, then offer it.
  task automatic push_xact(input logic [KEYW-1:0] k, input logic [127:0] blk, input string ctx);
    xact_t x;
    x.rk = key_expand(256'(k), KEYW);
`ifdef TB_DECRYPT
    ref_decrypt(256'(k), KEYW, blk, x.rnd, x.result);
`else
    ref_encrypt(256'(k), KEYW, blk, x.rnd, x.result);
`endif
    x.ctx = ctx;
    push_xact_raw(k, blk, x, ctx);
  endtask

  // End the current burst (see end_offers() above) and block until every
  // pushed transaction has been checked and popped.
  task automatic wait_drain();
    end_offers();
    while (bbq.size() != 0) @(posedge clk);
  endtask

  // out_ready generation, blackbox result check, whitebox per-stage check, and
  // shadow-pipeline shift, all in ONE always block -- deliberately, not split
  // across separate processes. Two (or more) independent `always @(posedge clk)`
  // blocks that each read a signal a DIFFERENT one of them drives via `<=` were
  // observed, empirically, to sometimes disagree about that signal's value on
  // the very edge it changes (e.g. the pop check here reading a stale out_ready
  // from what was then a separate backpressure-generator block, silently
  // skipping real pops). Keeping every reader of a given TB-driven signal in the
  // producer's own block sidesteps that regardless of its exact root cause.
  // Occupancy is read straight from the core's valid_pipe[]; shadow_*[0] is written
  // only by push_xact_raw (see there for why), so this block only ever shifts
  // it onward.
  always @(posedge clk) begin
    if (!rst_n) begin
      out_ready <= 1'b0;
      bp_ctr    <= 0;
    end else begin
      if (!bp_enable) out_ready <= 1'b1;
      else begin
        bp_ctr    <= bp_ctr + 1;
        out_ready <= (bp_ctr % 3) != 0;
      end

      if (out_valid && out_ready) begin
        if (bbq.size() == 0) note_error($sformatf("result [unexpected output, scoreboard empty] got=%032h", out_data));
        else begin
          pop_and_check_result();
        end
      end

      for (int i = 0; i <= NR; i++) begin
        if (`CORE.valid_pipe[i]) begin
          if (i == NR)
            expect128($sformatf("pipe rnd[%0d]", i), `CORE.rnd_pipe[i], shadow_result[i], string'(shadow_ctx[i]));
          else
            expect128($sformatf("pipe rnd[%0d]", i), `CORE.rnd_pipe[i], shadow_rnd[i][i], string'(shadow_ctx[i]));
          if (i < NR)
            for (int j = 0; j <= NR; j++)
              expect128($sformatf("pipe rk[%0d][%0d]", i, j), `CORE.rk_pipe[i][j], shadow_rk[i][j], string'(shadow_ctx[i]));
          expect128($sformatf("pipe indata[%0d]", i), `CORE.datain_pipe[i], shadow_indata[i], string'(shadow_ctx[i]));
          expect_key($sformatf("pipe key[%0d]", i), `CORE.key_pipe[i], shadow_key[i], string'(shadow_ctx[i]));
        end
      end

      if (`CORE.pipe_en) begin
        for (int i = NR; i >= 1; i--) begin
          shadow_result[i] <= shadow_result[i-1];
          shadow_rnd[i]    <= shadow_rnd[i-1];
          shadow_rk[i]     <= shadow_rk[i-1];
          shadow_indata[i] <= shadow_indata[i-1];
          shadow_key[i]    <= shadow_key[i-1];
          shadow_ctx[i]    <= shadow_ctx[i-1];
        end
      end
    end
  end

  `undef CORE
