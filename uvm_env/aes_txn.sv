class aes_txn extends uvm_sequence_item;

    rand logic [127:0] data;
    rand logic [127:0] key;
    rand bit           decrypt;   // 0 = encrypt, 1 = decrypt

         logic [127:0] result;
         logic [127:0] echo_data;
         logic [127:0] echo_key;

	 longint unsigned accept_cycle;
	 longint unsigned output_cycle;

    `uvm_object_utils(aes_txn)

    function new(string name = "aes_txn");
        super.new(name);
    endfunction

endclass
