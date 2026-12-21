class aes_test extends uvm_test;

    `uvm_component_utils(aes_test)

    aes_env env;
    int unsigned random_count = 100;

    function new(string name = "aes_test",
                 uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        void'($value$plusargs("NITEMS=%d", random_count));

        env = aes_env::type_id::create("env", this);
    endfunction

    task run_phase(uvm_phase phase);
        aes_fips_seq   fips;
        aes_random_seq random_seq;
        int unsigned expected_count;
        bit mode_coverage_ok;

        phase.raise_objection(this);

        // One known-answer encryption + one known-answer decryption.
        fips = aes_fips_seq::type_id::create("fips");
        fips.start(env.agent.sequencer);

        // Mixed AES-128 encrypt/decrypt random traffic.
        random_seq = aes_random_seq::type_id::create("random_seq");
        random_seq.count = random_count;
        random_seq.start(env.agent.sequencer);

        expected_count = random_count + 2;

        // Wait until scoreboard checks every sent transaction.
        wait (env.scb.checked >= expected_count);

        mode_coverage_ok = ((env.scb.encrypt_checked != 0) &&
                            (env.scb.decrypt_checked != 0));

        if ((env.scb.errors == 0) && mode_coverage_ok) begin
            `uvm_info(
                "AES_TEST_RESULT",
                $sformatf(
                    "TEST PASS: AES-128 combined total=%0d encrypt=%0d decrypt=%0d",
                    env.scb.checked,
                    env.scb.encrypt_checked,
                    env.scb.decrypt_checked
                ),
                UVM_NONE
            )
        end
        else begin
            `uvm_error(
                "AES_TEST_RESULT",
                $sformatf(
                    "TEST FAIL: total=%0d encrypt=%0d decrypt=%0d errors=%0d",
                    env.scb.checked,
                    env.scb.encrypt_checked,
                    env.scb.decrypt_checked,
                    env.scb.errors
                )
            )
        end

        phase.drop_objection(this);
    endtask

endclass
