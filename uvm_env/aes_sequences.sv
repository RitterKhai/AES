class aes_fips_seq extends uvm_sequence #(aes_txn);

    `uvm_object_utils(aes_fips_seq)

    function new(string name = "aes_fips_seq");
        super.new(name);
    endfunction

    task body();
        aes_txn req;

        // ---------------------------------------------------------------------
        // FIPS-197 AES-128 encryption known-answer vector
        // ---------------------------------------------------------------------
        req = aes_txn::type_id::create("fips_encrypt_req");

        start_item(req);
        req.decrypt = 1'b0;
        req.key     = 128'h000102030405060708090A0B0C0D0E0F;
        req.data    = 128'h00112233445566778899AABBCCDDEEFF;
        finish_item(req);

        `uvm_info(
            "AES_FIPS_SEQ",
            "Sent AES-128 ENCRYPT FIPS vector",
            UVM_MEDIUM
        )

        // ---------------------------------------------------------------------
        // FIPS-197 AES-128 decryption known-answer vector
        // ---------------------------------------------------------------------
        req = aes_txn::type_id::create("fips_decrypt_req");

        start_item(req);
        req.decrypt = 1'b1;
        req.key     = 128'h000102030405060708090A0B0C0D0E0F;
        req.data    = 128'h69C4E0D86A7B0430D8CDB78070B4C55A;
        finish_item(req);

        `uvm_info(
            "AES_FIPS_SEQ",
            "Sent AES-128 DECRYPT FIPS vector",
            UVM_MEDIUM
        )
    endtask

endclass


class aes_random_seq extends uvm_sequence #(aes_txn);

    `uvm_object_utils(aes_random_seq)

    int unsigned count = 100;

    function new(string name = "aes_random_seq");
        super.new(name);
    endfunction

    task body();
        aes_txn req;

        for (int unsigned i = 0; i < count; i++) begin
            req = aes_txn::type_id::create(
                $sformatf("random_req_%0d", i)
            );

            start_item(req);

            // Randomize data/key but force alternating mode. This guarantees
            // that every run exercises BOTH encrypt and decrypt paths.
            if (!req.randomize() with {
                    decrypt == (i % 2);
                })
                `uvm_fatal(
                    "AES_RAND",
                    $sformatf("aes_txn randomization failed at item %0d", i)
                )

            finish_item(req);
        end
    endtask

endclass
