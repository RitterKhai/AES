//==============================================================================
// aes_plan_sequences.sv
//
// AES-128 planned sequences based on:
//   AES_UVM_Enviroment.docx
//   Section 7 - Recommended Test List
//
// Current combined transaction:
//   data    : 128-bit AES input
//   key     : 128-bit AES key
//   decrypt : 0 = ENCRYPT
//             1 = DECRYPT
//
// The AES-128 driver now support back-to-back traffic, output backpressure
//and replay of an item interrupted by reset
//==============================================================================

class aes_plan_sequence_base extends uvm_sequence #(aes_txn);

    `uvm_object_utils(aes_plan_sequence_base)

    function new(string name = "aes_plan_sequence_base");
        super.new(name);
    endfunction

    task send_aes_item(
        input logic [127:0] data,
        input logic [127:0] key,
        input bit           decrypt,
        input string        item_name
    );
        aes_txn req;

        req = aes_txn::type_id::create(item_name);

        start_item(req);
        req.data    = data;
        req.key     = key;
        req.decrypt = decrypt;
        finish_item(req);
    endtask

endclass


//==============================================================================
// 1. SMOKE SEQUENCE
//
// One known AES-128 encryption transaction.
//==============================================================================
class aes_smoke_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_smoke_seq)

    function new(string name = "aes_smoke_seq");
        super.new(name);
    endfunction

    task body();

        // FIPS-197 AES-128 example
        // Key        = 000102030405060708090A0B0C0D0E0F
        // Plaintext  = 00112233445566778899AABBCCDDEEFF
        // Ciphertext = 69C4E0D86A7B0430D8CDB78070B4C55A
        send_aes_item(
            128'h00112233445566778899AABBCCDDEEFF,
            128'h000102030405060708090A0B0C0D0E0F,
            1'b0,
            "smoke_encrypt"
        );

    endtask

endclass


//==============================================================================
// 2. NIST / KNOWN-ANSWER SEQUENCE
//
// Every vector is tested in both directions:
//   plaintext  -> ENCRYPT -> ciphertext
//   ciphertext -> DECRYPT -> plaintext
//==============================================================================
class aes_nist_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_nist_seq)

    int unsigned sent_count;

    function new(string name = "aes_nist_seq");
        super.new(name);
        sent_count = 0;
    endfunction

    task send_pair(
        input logic [127:0] plaintext,
        input logic [127:0] key,
        input logic [127:0] ciphertext,
        input string        tag
    );

        send_aes_item(
            plaintext,
            key,
            1'b0,
            $sformatf("%s_encrypt", tag)
        );
        sent_count++;

        send_aes_item(
            ciphertext,
            key,
            1'b1,
            $sformatf("%s_decrypt", tag)
        );
        sent_count++;

    endtask

    task body();

        // FIPS-197 AES-128 example
        send_pair(
            128'h00112233445566778899AABBCCDDEEFF,
            128'h000102030405060708090A0B0C0D0E0F,
            128'h69C4E0D86A7B0430D8CDB78070B4C55A,
            "fips197"
        );

        // NIST SP 800-38A AES-128 ECB examples
        send_pair(
            128'h6BC1BEE22E409F96E93D7E117393172A,
            128'h2B7E151628AED2A6ABF7158809CF4F3C,
            128'h3AD77BB40D7A3660A89ECAF32466EF97,
            "nist_ecb_0"
        );

        send_pair(
            128'hAE2D8A571E03AC9C9EB76FAC45AF8E51,
            128'h2B7E151628AED2A6ABF7158809CF4F3C,
            128'hF5D3D58503B9699DE785895A96FDBAAF,
            "nist_ecb_1"
        );

        send_pair(
            128'h30C81C46A35CE411E5FBC1191A0A52EF,
            128'h2B7E151628AED2A6ABF7158809CF4F3C,
            128'h43B1CD7F598ECE23881B00E3ED030688,
            "nist_ecb_2"
        );

        send_pair(
            128'hF69F2445DF4F9B17AD2B417BE66C3710,
            128'h2B7E151628AED2A6ABF7158809CF4F3C,
            128'h7B0C785E27E8AD3F8223207104725DD4,
            "nist_ecb_3"
        );

    endtask

endclass


//==============================================================================
// 3. ZERO SEQUENCE
//
// Zero input and/or zero key combinations for both ENCRYPT and DECRYPT.
//==============================================================================
class aes_zero_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_zero_seq)

    int unsigned sent_count;

    function new(string name = "aes_zero_seq");
        super.new(name);
        sent_count = 0;
    endfunction

    task body();

        // ENCRYPT: zero data + zero key
        send_aes_item(
            128'h00000000000000000000000000000000,
            128'h00000000000000000000000000000000,
            1'b0,
            "zero_encrypt_data_key"
        );
        sent_count++;

        // ENCRYPT: zero data + non-zero key
        send_aes_item(
            128'h00000000000000000000000000000000,
            128'h000102030405060708090A0B0C0D0E0F,
            1'b0,
            "zero_encrypt_data"
        );
        sent_count++;

        // ENCRYPT: non-zero data + zero key
        send_aes_item(
            128'h00112233445566778899AABBCCDDEEFF,
            128'h00000000000000000000000000000000,
            1'b0,
            "zero_encrypt_key"
        );
        sent_count++;

        // DECRYPT: zero input + zero key
        send_aes_item(
            128'h00000000000000000000000000000000,
            128'h00000000000000000000000000000000,
            1'b1,
            "zero_decrypt_data_key"
        );
        sent_count++;

        // DECRYPT: zero input + non-zero key
        send_aes_item(
            128'h00000000000000000000000000000000,
            128'h000102030405060708090A0B0C0D0E0F,
            1'b1,
            "zero_decrypt_data"
        );
        sent_count++;

        // DECRYPT: non-zero input + zero key
        send_aes_item(
            128'h69C4E0D86A7B0430D8CDB78070B4C55A,
            128'h00000000000000000000000000000000,
            1'b1,
            "zero_decrypt_key"
        );
        sent_count++;

    endtask

endclass


//==============================================================================
// 4. ALL-ONES SEQUENCE
//
// All-one data/key and mixed zero/one combinations.
//==============================================================================
class aes_ones_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_ones_seq)

    int unsigned sent_count;

    function new(string name = "aes_ones_seq");
        super.new(name);
        sent_count = 0;
    endfunction

    task body();

        // ENCRYPT
        send_aes_item(
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            1'b0,
            "ones_encrypt_data_key"
        );
        sent_count++;

        send_aes_item(
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            128'h00000000000000000000000000000000,
            1'b0,
            "ones_encrypt_data_zero_key"
        );
        sent_count++;

        send_aes_item(
            128'h00000000000000000000000000000000,
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            1'b0,
            "ones_encrypt_zero_data_key"
        );
        sent_count++;

        // DECRYPT
        send_aes_item(
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            1'b1,
            "ones_decrypt_data_key"
        );
        sent_count++;

        send_aes_item(
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            128'h00000000000000000000000000000000,
            1'b1,
            "ones_decrypt_data_zero_key"
        );
        sent_count++;

        send_aes_item(
            128'h00000000000000000000000000000000,
            128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF,
            1'b1,
            "ones_decrypt_zero_data_key"
        );
        sent_count++;

    endtask

endclass


//==============================================================================
// 5. RANDOM SEQUENCE
//
// Data/key are randomized. Mode alternates so both directions are guaranteed
// to be exercised.
//==============================================================================
class aes_plan_random_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_plan_random_seq)

    int unsigned count;

    function new(string name = "aes_plan_random_seq");
        super.new(name);
        count = 100;
    endfunction

    task body();

        aes_txn req;
        int unsigned i;

        for (i = 0; i < count; i++) begin

            req = aes_txn::type_id::create(
                $sformatf("random_req_%0d", i)
            );

            start_item(req);

            if (!req.randomize()) begin
                `uvm_fatal(
                    "AES_RANDOMIZE",
                    $sformatf(
                        "Randomization failed for transaction %0d",
                        i
                    )
                )
            end

            // Guarantee both modes are exercised.
            req.decrypt = (i % 2);

            finish_item(req);

        end

    endtask

endclass


//==============================================================================
// 6. BACK-TO-BACK SEQUENCE
//
// No intentional sequence-side delay is inserted.
//
// The driver keeps in_valid asserted between consecutive accepted items.
//==============================================================================
class aes_back_to_back_seq extends aes_plan_sequence_base;

    `uvm_object_utils(aes_back_to_back_seq)

    int unsigned count;

    function new(string name = "aes_back_to_back_seq");
        super.new(name);
        count = 100;
    endfunction

    task body();

        aes_txn req;
        int unsigned i;

        for (i = 0; i < count; i++) begin

            req = aes_txn::type_id::create(
                $sformatf("back_to_back_req_%0d", i)
            );

            start_item(req);

            if (!req.randomize()) begin
                `uvm_fatal(
                    "AES_RANDOMIZE",
                    $sformatf(
                        "Back-to-back randomization failed at transaction %0d",
                        i
                    )
                )
            end

            req.decrypt = (i % 2);

            finish_item(req);

        end

    endtask

endclass
