// External expected answers + independent cycle model; all six DUTs coexist.
// Drive while clk is low, sample after NBA has settled (IEEE 1800-2023
// 4.4.2.4, pp.64-65). No checker state is advanced using DUT control signals.
module aes_protocol_lane #(
  parameter int KEYW = 128,
  parameter string MODE = "ENCRYPT",
  parameter string TAG = "enc128"
) (output bit done);
  timeunit 1ns;
  timeprecision 1ps;
  localparam int NR = KEYW / 32 + 6;
  localparam int DEPTH = NR + 1;
  localparam int MASKS = 1 << DEPTH;
  logic clk = 0, rst_n = 1, in_valid = 0, out_ready = 0;
  logic [127:0] in_data = 0;
  logic [KEYW-1:0] in_key = 0;
  wire in_ready, out_valid;
  wire [127:0] out_data, out_echo_data;
  wire [KEYW-1:0] out_echo_key;
  aes_top #(.MODE(MODE), .KEY_BITS(KEYW)) dut (.*);

  bit [NR:0] valid_model = '0;
  logic [127:0] result_model [0:NR], data_model [0:NR];
  logic [KEYW-1:0] key_model [0:NR];
  logic [KEYW-1:0] reset_key [0:DEPTH];
  logic [127:0] reset_data [0:DEPTH], reset_answer [0:DEPTH];
  bit driver_waiting = 0;
  logic [KEYW-1:0] held_key;
  logic [127:0] held_data;
  bit [3:0] control_seen [0:MASKS-1];
  bit [DEPTH:0] reset_seen = '0;
  bit [15:0] handshake_seen = '0;
  longint unsigned checks = 0, cycles = 0, accepted = 0, completed = 0, discarded = 0;
  int reset_count = 0, vectors = 0, max_stall = 0, stall_run = 0;
  int max_stream = 0, stream_run = 0;
  bit poison = 0, exhaustive = 0;
  bit took;
  logic [63:0] rng = 64'h6a09e667f3bcc909;
  logic [255:0] key_word;
  logic [127:0] data_word, answer_word;
  string vector_dir;
  int fd, scan_status, limit = 0, bin_count = 0;

  function automatic logic [63:0] random64();
    rng ^= rng >> 12;
    rng ^= rng << 25;
    rng ^= rng >> 27;
    return rng * 64'd2685821657736338717;
  endfunction

  task automatic require(input bit ok, input string message);
    checks++;
    if (!ok) $fatal(1, "%s cycle=%0d vector=%0d: %s", TAG, cycles, vectors, message);
  endtask

  task automatic check_state();
    require(out_valid === valid_model[NR], "output validity / latency");
    require(in_ready === (!valid_model[NR] || out_ready), "input readiness");
    for (int s = 0; s < DEPTH; s++)
      require(dut.g_core.u_core.valid_pipe[s] === valid_model[s], "stage validity");
    require(dut.g_core.u_core.pipe_en === (!valid_model[NR] || out_ready), "global enable");
    if (valid_model[NR]) begin
      require(out_data === result_model[NR],
              $sformatf("AES result got=%032h expected=%032h", out_data, result_model[NR]));
      require(out_echo_data === data_model[NR], "echo data alignment / stall stability");
      require(out_echo_key === key_model[NR], "echo key alignment / stall stability");
    end
  endtask

  task automatic tick(input bit offer, input bit ready,
                      input logic [KEYW-1:0] key,
                      input logic [127:0] data, input logic [127:0] answer,
                      output bit was_accepted);
    bit enable_model;
    int cross_bin, handshake_bin;
    require(!driver_waiting || (offer && key === held_key && data === held_data),
            "test driver changed an unaccepted transaction");
    in_valid = offer;
    out_ready = ready;
    in_key = key;
    in_data = data;
    // Invalid payloads are deliberately unknown in VCS; no output is checked
    // unless the independent validity model says it belongs to a real input.
    if (poison && !offer) begin
      in_key = cycles[0] ? 'x : 'z;
      in_data = cycles[0] ? 'z : 'x;
    end
    #2;
    check_state();
    enable_model = !valid_model[NR] || ready;
    cross_bin = 2 * int'(offer) + int'(ready);
    control_seen[int'(valid_model)][cross_bin] = 1;
    handshake_bin = 8 * int'(offer) + 4 * int'(enable_model) +
                    2 * int'(valid_model[NR]) + int'(ready);
    handshake_seen[handshake_bin] = 1;
    was_accepted = offer && enable_model;
    driver_waiting = offer && !enable_model;
    held_key = key;
    held_data = data;
    if (valid_model[NR] && ready) completed++;
    if (was_accepted) accepted++;
    if (!enable_model) stall_run++;
    else stall_run = 0;
    if (stall_run > max_stall) max_stall = stall_run;
    if (was_accepted && valid_model[NR] && ready) stream_run++;
    else stream_run = 0;
    if (stream_run > max_stream) max_stream = stream_run;
    clk = 1;
    if (enable_model) begin
      for (int s = NR; s > 0; s--) begin
        valid_model[s] = valid_model[s-1];
        result_model[s] = result_model[s-1];
        data_model[s] = data_model[s-1];
        key_model[s] = key_model[s-1];
      end
      valid_model[0] = offer;
      result_model[0] = answer;
      data_model[0] = data;
      key_model[0] = key;
    end
    cycles++;
    #2;
    check_state();
    clk = 0;
    #1;
  endtask

  task automatic reset_async();
    int occupancy;
    occupancy = $countones(valid_model);
    discarded += 64'(occupancy);
    reset_seen[occupancy] = 1;
    reset_count++;
    // A pulse entirely between active clock edges verifies asynchronous reset.
    #1;
    rst_n = 0;
    valid_model = '0;
    driver_waiting = 0;
    #1;
    require(out_valid === 1'b0, "asynchronous output-valid clear");
    for (int s = 0; s < DEPTH; s++)
      require(dut.g_core.u_core.valid_pipe[s] === 1'b0, "asynchronous stage-valid clear");
    rst_n = 1;
    in_valid = 0;
    #1;
    check_state();
    stall_run = 0;
    stream_run = 0;
  endtask

  task automatic drain();
    repeat (DEPTH + 2) tick(0, 1, '0, '0, '0, took);
    require(valid_model == '0, "pipeline failed to drain");
    require(accepted == completed + discarded, "accepted/completed/reset-discard accounting");
  endtask

  initial begin : run
    bit ready;
    logic [63:0] r;
    done = 0;
    void'($value$plusargs("VECTORS=%s", vector_dir));
    void'($value$plusargs("LIMIT=%d", limit));
    void'($value$plusargs("SEED=%h", rng));
    rng ^= 64'(KEYW) ^ ((MODE == "DECRYPT") ? 64'hdecc : 64'hecc0);
    require(rng != 0, "zero PRNG seed");
    poison = $test$plusargs("POISON");
    exhaustive = $test$plusargs("EXHAUSTIVE");
    reset_async();
    // Reset held across edges, with input valid and output not ready.
    rst_n = 0;
    in_valid = 1;
    repeat (3) begin
      #2; clk = 1; #2;
      require(out_valid === 1'b0, "held reset");
      clk = 0;
    end
    rst_n = 1;
    in_valid = 0;
    fd = $fopen({vector_dir, "/", TAG, ".txt"}, "r");
    require(fd != 0, "cannot open vector file");
    while (!$feof(fd) && (limit == 0 || vectors < limit)) begin
      scan_status = $fscanf(fd, "%h %h %h\n", key_word, data_word, answer_word);
      require(scan_status == 3, "malformed vector file");
      reset_key[vectors % (DEPTH+1)] = key_word[KEYW-1:0];
      reset_data[vectors % (DEPTH+1)] = data_word;
      reset_answer[vectors % (DEPTH+1)] = answer_word;
      // Alternate sustained full rate and randomized backpressure/input gaps.
      // Once offered, a transaction is held unchanged until acceptance.
      if ((vectors / 256) % 2 != 0) begin
        r = random64();
        repeat (int'(r[2:0])) begin
          r = random64();
          tick(0, r[0], '0, '0, '0, took);
        end
      end
      took = 0;
      while (!took) begin
        r = random64();
        ready = ((vectors / 256) % 2 == 0) || (r[2:0] > 2);
        tick(1, ready, key_word[KEYW-1:0], data_word, answer_word, took);
      end
      vectors++;
    end
    $fclose(fd);
    require(vectors >= DEPTH+1, "not enough vectors for reset recovery");
    drain();
    $display("VECTORS_PASS %s vectors=%0d", TAG, vectors);

    // Abort at every occupancy including full output stall; recover without
    // ghost outputs, and then complete a fresh transaction after each reset.
    for (int occupancy = 0; occupancy <= DEPTH; occupancy++) begin
      for (int slot = 0; slot < occupancy; slot++)
        tick(1, 0, reset_key[slot], reset_data[slot], reset_answer[slot], took);
      if (occupancy == DEPTH)
        repeat (64) tick(1, 0, key_word[KEYW-1:0], data_word, answer_word, took);
      reset_async();
      tick(1, 1, reset_key[DEPTH], reset_data[DEPTH], reset_answer[DEPTH], took);
      drain();
    end
    require(&reset_seen, "missing reset occupancy coverage");
    require(max_stall >= 64, "missing prolonged stall");
    require(max_stream >= 128, "missing sustained one-block-per-cycle throughput");

    if (exhaustive) begin
      poison = 0;
      // Reach every valid-bit pattern using legal inputs, without force/deposit.
      // Cross every pattern with both input-valid and output-ready values.
      // Constant, externally validated payload keeps this control sweep cheap.
      for (int mask = 0; mask < MASKS; mask++) begin
        for (int iv = 0; iv < 2; iv++) begin
          for (int rd = 0; rd < 2; rd++) begin
            reset_async();
            for (int s = NR; s >= 0; s--)
              tick(1'((mask >> s) & 1), 1,
                   key_word[KEYW-1:0], data_word, answer_word, took);
            require(int'(valid_model) == mask, "control pattern construction");
            tick(1'(iv), 1'(rd), key_word[KEYW-1:0], data_word, answer_word, took);
          end
        end
      end
      for (int mask = 0; mask < MASKS; mask++) begin
        require(&control_seen[mask], "missing control cross coverage");
        bin_count += $countones(control_seen[mask]);
      end
      $display("CONTROL_PASS %s bins=%0d/%0d", TAG, bin_count, MASKS * 4);
    end
    reset_async();
    drain();
    $display("PROTOCOL_PASS %s cycles=%0d vectors=%0d checks=%0d accepted=%0d completed=%0d discarded=%0d resets=%0d reset_bins=%0d/%0d max_stall=%0d max_stream=%0d handshake=%04h",
             TAG, cycles, vectors, checks, accepted, completed, discarded, reset_count,
             $countones(reset_seen), DEPTH+1, max_stall, max_stream, handshake_seen);
    done = 1;
  end
endmodule

module tb_protocol;
  timeunit 1ns;
  timeprecision 1ps;
  wire [5:0] done;
  aes_protocol_lane #(128, "ENCRYPT", "enc128") e128(done[0]);
  aes_protocol_lane #(192, "ENCRYPT", "enc192") e192(done[1]);
  aes_protocol_lane #(256, "ENCRYPT", "enc256") e256(done[2]);
  aes_protocol_lane #(128, "DECRYPT", "dec128") d128(done[3]);
  aes_protocol_lane #(192, "DECRYPT", "dec192") d192(done[4]);
  aes_protocol_lane #(256, "DECRYPT", "dec256") d256(done[5]);
  initial begin
    wait (&done);
    $display("MATRIX_PASS all six configurations");
    $finish;
  end
  initial begin
    #1s;
    $fatal(1, "watchdog: protocol regression did not finish");
  end
endmodule
