module dec128_imix_single_col (
	input  [7:0] in3, in2, in1, in0,
	output [7:0] s3, s2, s1, s0
);

	wire [7:0] s3e, s2b, s1d, s09;
	wire [7:0] s39, s2e, s1b, s0d;
	wire [7:0] s3d, s29, s1e, s0b;
	wire [7:0] s3b, s2d, s19, s0e;

	dec128_poly_mul p0 (
		.a(8'h0e),
		.b(in3),
		.result(s3e)
	);

	dec128_poly_mul p1 (
		.a(8'h0b),
		.b(in2),
		.result(s2b)
	);

	dec128_poly_mul p2 (
		.a(8'h0d),
		.b(in1),
		.result(s1d)
	);

	dec128_poly_mul p3 (
		.a(8'h09),
		.b(in0),
		.result(s09)
	);

///////////////////

	dec128_poly_mul p4 (
		.a(8'h09),
		.b(in3),
		.result(s39)
	);

	dec128_poly_mul p5 (
		.a(8'h0e),
		.b(in2),
		.result(s2e)
	);

	dec128_poly_mul p6 (
		.a(8'h0b),
		.b(in1),
		.result(s1b)
	);

	dec128_poly_mul p7 (
		.a(8'h0d),
		.b(in0),
		.result(s0d)
	);

///////////////////

	dec128_poly_mul p8 (
		.a(8'h0d),
		.b(in3),
		.result(s3d)
	);

	dec128_poly_mul p9 (
		.a(8'h09),
		.b(in2),
		.result(s29)
	);

	dec128_poly_mul pa (
		.a(8'h0e),
		.b(in1),
		.result(s1e)
	);

	dec128_poly_mul pb (
		.a(8'h0b),
		.b(in0),
		.result(s0b)
	);

///////////////////

	dec128_poly_mul pc (
		.a(8'h0b),
		.b(in3),
		.result(s3b)
	);

	dec128_poly_mul pd (
		.a(8'h0d),
		.b(in2),
		.result(s2d)
	);

	dec128_poly_mul pe (
		.a(8'h09),
		.b(in1),
		.result(s19)
	);

	dec128_poly_mul pf (
		.a(8'h0e),
		.b(in0),
		.result(s0e)
	);

	assign s3 = s3e ^ s2b ^ s1d ^ s09;
	assign s2 = s39 ^ s2e ^ s1b ^ s0d;
	assign s1 = s3d ^ s29 ^ s1e ^ s0b;
	assign s0 = s3b ^ s2d ^ s19 ^ s0e;

endmodule