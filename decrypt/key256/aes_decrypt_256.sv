module aes_decrypt_256 (
	input  logic         clk,
	input  logic         rst_n,      // async, active-low

	input  logic         in_valid,
	output logic         in_ready,
	input  logic [127:0] in_data,
	input  logic [255:0] in_key,

	output logic         out_valid,
	input  logic         out_ready,
	output logic [127:0] out_data,

	// out_echo_data/out_echo_key are the original in_data/in_key that produced
	// THIS out_data, carried down the pipeline alongside the computation itself
	// (datain_pipe/key_pipe below) so a consumer sees all three together at the
	// same out_valid handshake without having to separately track which in_key
	// went with which in-flight transaction.
	output logic [127:0] out_echo_data,
	output logic [255:0] out_echo_key
);

	localparam int NR = 14;

	// keybundle[i] = round key i (i=0 is the raw user key, i=NR the last expanded
	// key) -- the FORWARD key-schedule index, same as the encrypt variants. This
	// variant's InvCipher consumes them in descending order (key14 first, key0
	// last); only which index each stage reads differs from encrypt, not how the
	// bundle is built or carried. The whole bundle rides down the pipeline
	// unchanged at every stage rather than only the one key each stage consumes
	// -- simpler and safer to verify than a shrinking per-stage bundle, at the
	// cost of extra flops.
	typedef logic [127:0] keybundle_t [0:NR];

	logic         pipe_en;
	logic         valid_pipe  [0:NR];
	logic [127:0] rnd_pipe    [0:NR];   // rnd_pipe[NR] is the plaintext
	keybundle_t   rk_pipe     [0:NR-1];
	logic [127:0] datain_pipe [0:NR];   // in_data, echoed through unchanged
	logic [255:0] key_pipe    [0:NR];   // in_key,  echoed through unchanged

	assign pipe_en       = ~(valid_pipe[NR] & ~out_ready);
	assign in_ready      = pipe_en;
	assign out_valid     = valid_pipe[NR];
	assign out_data      = rnd_pipe[NR];
	assign out_echo_data = datain_pipe[NR];
	assign out_echo_key  = key_pipe[NR];

	// ---- stage 0: key expansion + initial whitening with the LAST round key --
	wire [255:0] exp1, exp2, exp3, exp4, exp5, exp6;
	wire [127:0] exp7;
	wire [127:0] rnd0_comb;
	keybundle_t  bundle0_comb;

	dec256_key_expansion kexp (
		.user_key(in_key),
		.round1(exp1),
		.round2(exp2),
		.round3(exp3),
		.round4(exp4),
		.round5(exp5),
		.round6(exp6),
		.round7(exp7)
	);

	wire [127:0] rk0, rk1, rk2, rk3, rk4, rk5, rk6, rk7, rk8, rk9, rk10, rk11, rk12, rk13, rk14;

	assign {rk0, rk1, rk2, rk3, rk4, rk5, rk6, rk7, rk8, rk9, rk10, rk11, rk12, rk13, rk14} = {in_key, exp1, exp2, exp3, exp4, exp5, exp6, exp7};

	dec256_add_round_key s0 (
		.before_add(in_data),
		.round_key(rk14),
		.after_add(rnd0_comb)
	);

	assign bundle0_comb  = '{rk0, rk1, rk2, rk3, rk4, rk5, rk6, rk7, rk8, rk9, rk10, rk11, rk12, rk13, rk14};

	always_ff @(posedge clk or negedge rst_n)
		if (!rst_n)       valid_pipe[0] <= 1'b0;
		else if (pipe_en) valid_pipe[0] <= in_valid & in_ready;

	always_ff @(posedge clk)
		if (pipe_en) begin
			rnd_pipe[0]    <= rnd0_comb;
			rk_pipe[0]     <= bundle0_comb;
			datain_pipe[0] <= in_data;
			key_pipe[0]    <= in_key;
		end

	// ---- stages 1..13: dec256_single_round (InvShiftRows/InvSubBytes/ARK/InvMixColumns),
	// round keys descending: rk13, rk12, ..., rk1 -------------------------------
	wire [127:0] rnd1_comb, rnd2_comb, rnd3_comb, rnd4_comb, rnd5_comb, rnd6_comb;
	wire [127:0] rnd7_comb, rnd8_comb, rnd9_comb, rnd10_comb, rnd11_comb, rnd12_comb, rnd13_comb;

	dec256_single_round r1  (.before_round(rnd_pipe[0]),  .round_key(rk_pipe[0][13]),  .after_round(rnd1_comb));
	dec256_single_round r2  (.before_round(rnd_pipe[1]),  .round_key(rk_pipe[1][12]),  .after_round(rnd2_comb));
	dec256_single_round r3  (.before_round(rnd_pipe[2]),  .round_key(rk_pipe[2][11]),  .after_round(rnd3_comb));
	dec256_single_round r4  (.before_round(rnd_pipe[3]),  .round_key(rk_pipe[3][10]),  .after_round(rnd4_comb));
	dec256_single_round r5  (.before_round(rnd_pipe[4]),  .round_key(rk_pipe[4][9]),   .after_round(rnd5_comb));
	dec256_single_round r6  (.before_round(rnd_pipe[5]),  .round_key(rk_pipe[5][8]),   .after_round(rnd6_comb));
	dec256_single_round r7  (.before_round(rnd_pipe[6]),  .round_key(rk_pipe[6][7]),   .after_round(rnd7_comb));
	dec256_single_round r8  (.before_round(rnd_pipe[7]),  .round_key(rk_pipe[7][6]),   .after_round(rnd8_comb));
	dec256_single_round r9  (.before_round(rnd_pipe[8]),  .round_key(rk_pipe[8][5]),   .after_round(rnd9_comb));
	dec256_single_round r10 (.before_round(rnd_pipe[9]),  .round_key(rk_pipe[9][4]),   .after_round(rnd10_comb));
	dec256_single_round r11 (.before_round(rnd_pipe[10]), .round_key(rk_pipe[10][3]),  .after_round(rnd11_comb));
	dec256_single_round r12 (.before_round(rnd_pipe[11]), .round_key(rk_pipe[11][2]),  .after_round(rnd12_comb));
	dec256_single_round r13 (.before_round(rnd_pipe[12]), .round_key(rk_pipe[12][1]),  .after_round(rnd13_comb));

	always_ff @(posedge clk or negedge rst_n)
		if (!rst_n) begin
			valid_pipe[1]  <= 1'b0;
			valid_pipe[2]  <= 1'b0;
			valid_pipe[3]  <= 1'b0;
			valid_pipe[4]  <= 1'b0;
			valid_pipe[5]  <= 1'b0;
			valid_pipe[6]  <= 1'b0;
			valid_pipe[7]  <= 1'b0;
			valid_pipe[8]  <= 1'b0;
			valid_pipe[9]  <= 1'b0;
			valid_pipe[10] <= 1'b0;
			valid_pipe[11] <= 1'b0;
			valid_pipe[12] <= 1'b0;
			valid_pipe[13] <= 1'b0;
		end else if (pipe_en) begin
			valid_pipe[1]  <= valid_pipe[0];
			valid_pipe[2]  <= valid_pipe[1];
			valid_pipe[3]  <= valid_pipe[2];
			valid_pipe[4]  <= valid_pipe[3];
			valid_pipe[5]  <= valid_pipe[4];
			valid_pipe[6]  <= valid_pipe[5];
			valid_pipe[7]  <= valid_pipe[6];
			valid_pipe[8]  <= valid_pipe[7];
			valid_pipe[9]  <= valid_pipe[8];
			valid_pipe[10] <= valid_pipe[9];
			valid_pipe[11] <= valid_pipe[10];
			valid_pipe[12] <= valid_pipe[11];
			valid_pipe[13] <= valid_pipe[12];
		end

	always_ff @(posedge clk)
		if (pipe_en) begin
			rnd_pipe[1]  <= rnd1_comb;  rk_pipe[1]  <= rk_pipe[0];  datain_pipe[1]  <= datain_pipe[0];  key_pipe[1]  <= key_pipe[0];
			rnd_pipe[2]  <= rnd2_comb;  rk_pipe[2]  <= rk_pipe[1];  datain_pipe[2]  <= datain_pipe[1];  key_pipe[2]  <= key_pipe[1];
			rnd_pipe[3]  <= rnd3_comb;  rk_pipe[3]  <= rk_pipe[2];  datain_pipe[3]  <= datain_pipe[2];  key_pipe[3]  <= key_pipe[2];
			rnd_pipe[4]  <= rnd4_comb;  rk_pipe[4]  <= rk_pipe[3];  datain_pipe[4]  <= datain_pipe[3];  key_pipe[4]  <= key_pipe[3];
			rnd_pipe[5]  <= rnd5_comb;  rk_pipe[5]  <= rk_pipe[4];  datain_pipe[5]  <= datain_pipe[4];  key_pipe[5]  <= key_pipe[4];
			rnd_pipe[6]  <= rnd6_comb;  rk_pipe[6]  <= rk_pipe[5];  datain_pipe[6]  <= datain_pipe[5];  key_pipe[6]  <= key_pipe[5];
			rnd_pipe[7]  <= rnd7_comb;  rk_pipe[7]  <= rk_pipe[6];  datain_pipe[7]  <= datain_pipe[6];  key_pipe[7]  <= key_pipe[6];
			rnd_pipe[8]  <= rnd8_comb;  rk_pipe[8]  <= rk_pipe[7];  datain_pipe[8]  <= datain_pipe[7];  key_pipe[8]  <= key_pipe[7];
			rnd_pipe[9]  <= rnd9_comb;  rk_pipe[9]  <= rk_pipe[8];  datain_pipe[9]  <= datain_pipe[8];  key_pipe[9]  <= key_pipe[8];
			rnd_pipe[10] <= rnd10_comb; rk_pipe[10] <= rk_pipe[9];  datain_pipe[10] <= datain_pipe[9];  key_pipe[10] <= key_pipe[9];
			rnd_pipe[11] <= rnd11_comb; rk_pipe[11] <= rk_pipe[10]; datain_pipe[11] <= datain_pipe[10]; key_pipe[11] <= key_pipe[10];
			rnd_pipe[12] <= rnd12_comb; rk_pipe[12] <= rk_pipe[11]; datain_pipe[12] <= datain_pipe[11]; key_pipe[12] <= key_pipe[11];
			rnd_pipe[13] <= rnd13_comb; rk_pipe[13] <= rk_pipe[12]; datain_pipe[13] <= datain_pipe[12]; key_pipe[13] <= key_pipe[12];
		end

	// ---- stage 14 (final): InvShiftRows + InvSubBytes + AddRoundKey(raw key) --
	wire [127:0] rndshift_comb, rndsub_comb, plain_comb;

	dec256_inv_shift_rows shift (
		.before_shift(rnd_pipe[13]),
		.after_shift(rndshift_comb)
	);

	dec256_inv_sub_bytes sub (
		.before_sub(rndshift_comb),
		.after_sub(rndsub_comb)
	);

	dec256_add_round_key s14 (
		.before_add(rndsub_comb),
		.round_key(rk_pipe[13][0]),
		.after_add(plain_comb)
	);

	always_ff @(posedge clk or negedge rst_n)
		if (!rst_n)       valid_pipe[NR] <= 1'b0;
		else if (pipe_en) valid_pipe[NR] <= valid_pipe[NR-1];

	always_ff @(posedge clk)
		if (pipe_en) begin
			rnd_pipe[NR]    <= plain_comb;
			datain_pipe[NR] <= datain_pipe[NR-1];
			key_pipe[NR]    <= key_pipe[NR-1];
		end

endmodule
