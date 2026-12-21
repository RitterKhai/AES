// Exhaustive finite primitive domains and position-sensitive transform checks.
module tb_primitives;
  timeunit 1ns;
  timeprecision 1ps;
  import aes_ref_pkg::*;
  logic [7:0] a = 0, b = 0;
  logic [3:0] sel = 0;
  logic [2:0] amount = 0;
  logic [127:0] data = 0, key = 0;
  wire [7:0] sb[6], isb[3], product[3], shifted_byte[3];
  wire [31:0] rc[6], rot[6], irot[3];
  wire [127:0] sub[6], shift[6], mix[6], ark[6], round_result[6];
  longint unsigned checks = 0;
  logic [63:0] rng = 64'h510e527fade682d1;

`define COMMON(PR, I) \
  PR``_sbox sbox_``PR(.a(a), .c(sb[I])); \
  PR``_rcon rcon_``PR(.sel(sel), .outs(rc[I])); \
  PR``_add_round_key ark_``PR(.before_add(data), .round_key(key), .after_add(ark[I])); \
  PR``_rotate_word rot_``PR(.in_data(data[31:0]), .out_data(rot[I])); \
  PR``_single_round round_``PR(.before_round(data), .round_key(key), .after_round(round_result[I]));
`define ENC(PR, I) \
  `COMMON(PR, I) \
  PR``_sub_bytes sub_``PR(.before_sub(data), .after_sub(sub[I])); \
  PR``_shift_rows shift_``PR(.before_shift(data), .after_shift(shift[I])); \
  PR``_mix_columns mix_``PR(.before_mix(data), .after_mix(mix[I]));
`define DEC(PR, I, J) \
  `COMMON(PR, I) \
  PR``_inv_sbox isbox_``PR(.sbin(a), .sbout(isb[J])); \
  PR``_poly_mul mul_``PR(.a(a), .b(b), .result(product[J])); \
  PR``_poly_shift pshift_``PR(.bef(a), .amount(amount), .aft(shifted_byte[J])); \
  PR``_inv_rotate_word irot_``PR(.in_data(data[31:0]), .out_data(irot[J])); \
  PR``_inv_sub_bytes sub_``PR(.before_sub(data), .after_sub(sub[I])); \
  PR``_inv_shift_rows shift_``PR(.before_shift(data), .after_shift(shift[I])); \
  PR``_inv_mix_columns mix_``PR(.before_mix(data), .after_mix(mix[I]));
  `ENC(enc128, 0)
  `ENC(enc192, 1)
  `ENC(enc256, 2)
  `DEC(dec128, 3, 0)
  `DEC(dec192, 4, 1)
  `DEC(dec256, 5, 2)
`undef DEC
`undef ENC
`undef COMMON

  task automatic check(input logic [127:0] got, input logic [127:0] want,
                       input string label_name, input int index);
    checks++;
    if (got !== want)
      $fatal(1, "%s[%0d] a=%h b=%h data=%h key=%h got=%h want=%h",
             label_name, index, a, b, data, key, got, want);
  endtask

  function automatic logic [63:0] random64();
    rng ^= rng >> 12;
    rng ^= rng << 25;
    rng ^= rng >> 27;
    return rng * 64'd2685821657736338717;
  endfunction

  task automatic transforms();
    state_t s, round_state;
    s = unpack128(data);
    #1;
    for (int i = 0; i < 6; i++) begin
      check(ark[i], data ^ key, "add_round_key", i);
      check(128'(rot[i]), 128'({data[23:0], data[31:24]}), "rotate_word", i);
      if (i < 3) begin
        check(sub[i], pack128(sub_bytes_f(s)), "sub_bytes", i);
        check(shift[i], pack128(shift_rows_f(s)), "shift_rows", i);
        check(mix[i], pack128(mix_columns_f(s)), "mix_columns", i);
        round_state = mix_columns_f(shift_rows_f(sub_bytes_f(s)));
        check(round_result[i], pack128(round_state) ^ key, "single_round", i);
      end else begin
        check(128'(irot[i-3]), 128'({data[7:0], data[31:8]}), "inv_rotate_word", i);
        check(sub[i], pack128(inv_sub_bytes_f(s)), "inv_sub_bytes", i);
        check(shift[i], pack128(inv_shift_rows_f(s)), "inv_shift_rows", i);
        check(mix[i], pack128(inv_mix_columns_f(s)), "inv_mix_columns", i);
        round_state = inv_sub_bytes_f(inv_shift_rows_f(s));
        round_state = inv_mix_columns_f(unpack128(pack128(round_state) ^ key));
        check(round_result[i], pack128(round_state), "inv_single_round", i);
      end
    end
  endtask

  initial begin
    logic [7:0] expected_byte;
    logic [31:0] expected_rc;
    for (int value = 0; value < 256; value++) begin
      a = 8'(value);
      #1;
      for (int i = 0; i < 6; i++) check(128'(sb[i]), 128'(sbox_of(a)), "sbox", i);
      for (int i = 0; i < 3; i++) check(128'(isb[i]), 128'(inv_sbox_of(a)), "inv_sbox", i);
    end
    for (int value = 0; value < 16; value++) begin
      sel = 4'(value);
      expected_byte = 1;
      for (int n = 1; n < value; n++) expected_byte = xtime(expected_byte);
      expected_rc = (value >= 1 && value <= 10) ? {expected_byte, 24'b0} : 0;
      #1;
      for (int i = 0; i < 6; i++) check(128'(rc[i]), 128'(expected_rc), "rcon", i);
    end
    for (int x = 0; x < 256; x++) begin
      a = 8'(x);
      for (int y = 0; y < 256; y++) begin
        b = 8'(y);
        #1;
        for (int i = 0; i < 3; i++) check(128'(product[i]), 128'(gmul(a,b)), "poly_mul", i);
      end
      for (int n = 0; n < 8; n++) begin
        amount = 3'(n);
        expected_byte = a;
        repeat (n) expected_byte = xtime(expected_byte);
        #1;
        for (int i = 0; i < 3; i++) check(128'(shifted_byte[i]), 128'(expected_byte), "poly_shift", i);
      end
    end
    // Every byte value in every input byte position; include distinct round
    // keys so AddRoundKey ordering cannot hide behind a zero or symmetric key.
    for (int pos = 0; pos < 16; pos++) begin
      for (int value = 0; value < 256; value++) begin
        data = 0;
        data[pos*8 +: 8] = 8'(value);
        key = {random64(), random64()};
        transforms();
      end
    end
    for (int value = 0; value < 256; value++) begin
      data = {16{8'(value)}};
      key = ~data;
      transforms();
    end
    for (int n = 0; n < 1000; n++) begin
      data = {random64(), random64()};
      key = {random64(), random64()};
      transforms();
    end
    $display("PRIMITIVES_PASS checks=%0d sbox=6x256 inv_sbox=3x256 rcon=6x16 poly_mul=3x65536 poly_shift=3x2048 transforms=6x5352", checks);
    $finish;
  end
endmodule
