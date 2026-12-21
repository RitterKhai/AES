module enc128_sub_bytes(
	input  [127:0] before_sub,
	output [127:0] after_sub
);

	enc128_sbox byte0 (.a(before_sub[127:120]), .c(after_sub[127:120]));
	enc128_sbox byte1 (.a(before_sub[119:112]), .c(after_sub[119:112]));
	enc128_sbox byte2 (.a(before_sub[111:104]), .c(after_sub[111:104]));
	enc128_sbox byte3 (.a(before_sub[103:96]), .c(after_sub[103:96]));
	enc128_sbox byte4 (.a(before_sub[95:88]), .c(after_sub[95:88]));
	enc128_sbox byte5 (.a(before_sub[87:80]), .c(after_sub[87:80]));
	enc128_sbox byte6 (.a(before_sub[79:72]), .c(after_sub[79:72]));
	enc128_sbox byte7 (.a(before_sub[71:64]), .c(after_sub[71:64]));
	enc128_sbox byte8 (.a(before_sub[63:56]), .c(after_sub[63:56]));
	enc128_sbox byte9 (.a(before_sub[55:48]), .c(after_sub[55:48]));
	enc128_sbox byteA (.a(before_sub[47:40]), .c(after_sub[47:40]));
	enc128_sbox byteB (.a(before_sub[39:32]), .c(after_sub[39:32]));
	enc128_sbox byteC (.a(before_sub[31:24]), .c(after_sub[31:24]));
	enc128_sbox byteD (.a(before_sub[23:16]), .c(after_sub[23:16]));
	enc128_sbox byteE (.a(before_sub[15:8]), .c(after_sub[15:8]));
	enc128_sbox byteF (.a(before_sub[7:0]), .c(after_sub[7:0]));

endmodule