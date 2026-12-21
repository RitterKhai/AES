interface aes_if(input logic clk);

    logic         rst_n;

    // Input streaming side
    logic         in_valid;
    logic         in_ready;
    logic [127:0] in_data;
    logic [127:0] in_key;
    logic         in_decrypt;   // 0 = encrypt, 1 = decrypt

    // Output streaming side
    logic         out_valid;
    logic         out_ready;
    logic [127:0] out_data;
    logic [127:0] out_echo_data;
    logic [127:0] out_echo_key;

endinterface
