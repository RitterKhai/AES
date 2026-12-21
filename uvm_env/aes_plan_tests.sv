//==============================================================================
// aes_plan_tests.sv
//
// AES-128 verification tests:
//
// 1. aes_smoke_test
// 2. aes_nist_test
// 3. aes_zero_test
// 4. aes_ones_test
// 5. aes_random_test
// 6. aes_back_to_back_test
// 7. aes_backpressure_test
// 8. aes_reset_test
//==============================================================================



//==============================================================================
// BASE TEST
//==============================================================================
class aes_plan_base_test extends uvm_test;

    `uvm_component_utils(aes_plan_base_test)


    aes_env     env;
    aes_uvm_cfg cfg;


    int unsigned nitems;


    function new(
        string        name   = "aes_plan_base_test",
        uvm_component parent = null
    );

        super.new(name, parent);

        nitems = 100;

    endfunction


    //==========================================================================
    // BUILD
    //==========================================================================
    function void build_phase(uvm_phase phase);

        super.build_phase(phase);


        //--------------------------------------------------------------
        // Optional:
        //
        // +NITEMS=xxx
        //--------------------------------------------------------------
        void'(
            $value$plusargs(
                "NITEMS=%d",
                nitems
            )
        );


        //--------------------------------------------------------------
        // Get common environment configuration
        //--------------------------------------------------------------
        if (!uvm_config_db#(aes_uvm_cfg)::get(
                this,
                "",
                "cfg",
                cfg
            ))
        begin

            `uvm_fatal(
                "NOCFG",
                "aes_uvm_cfg was not supplied to test"
            )

        end


        //--------------------------------------------------------------
        // Create environment
        //--------------------------------------------------------------
        env = aes_env::type_id::create(
            "env",
            this
        );

    endfunction


    //==========================================================================
    // WAIT FOR CHECKED TRANSACTIONS
    //==========================================================================
    task wait_for_checked(
        input int unsigned expected_count,
        input string       test_name
    );

        wait (
            env.scb.checked >= expected_count
        );


        `uvm_info(
            "AES_TEST_WAIT",
            $sformatf(
                "%s: scoreboard checked %0d / %0d transactions",
                test_name,
                env.scb.checked,
                expected_count
            ),
            UVM_LOW
        )

    endtask


    //==========================================================================
    // WAIT FOR SCOREBOARD TO DRAIN
    //==========================================================================
    task wait_for_scoreboard_idle();

        //--------------------------------------------------------------
        // Avoid same-timestep race between:
        //
        // sequence completion
        // monitor ap.write()
        // scoreboard FIFO update
        //--------------------------------------------------------------
        @(posedge cfg.vif.clk);


        while (!env.scb.is_idle())
            @(posedge cfg.vif.clk);

    endtask


    //==========================================================================
    // REPORT TEST RESULT
    //==========================================================================
    task report_test_result(
        input string test_name
    );

        if (
            (env.scb.errors == 0) &&
            env.scb.is_idle()
        )
        begin

            `uvm_info(
                "AES_TEST_RESULT",
                $sformatf(
                    "TEST PASS: %s checked=%0d errors=%0d",
                    test_name,
                    env.scb.checked,
                    env.scb.errors
                ),
                UVM_NONE
            )

        end


        else begin

            `uvm_error(
                "AES_TEST_RESULT",
                $sformatf(
                    "TEST FAIL: %s checked=%0d errors=%0d pending_in=%0d pending_out=%0d",
                    test_name,
                    env.scb.checked,
                    env.scb.errors,
                    env.scb.input_fifo.used(),
                    env.scb.output_fifo.used()
                )
            )

        end

    endtask


endclass



//==============================================================================
// 1. SMOKE TEST
//==============================================================================
class aes_smoke_test extends aes_plan_base_test;

    `uvm_component_utils(aes_smoke_test)


    function new(
        string        name   = "aes_smoke_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_smoke_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b0;
        cfg.ready_mode   = 0;


        seq = aes_smoke_seq::type_id::create(
            "seq"
        );


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            1,
            "aes_smoke_test"
        );


        wait_for_scoreboard_idle();


        report_test_result(
            "aes_smoke_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 2. NIST TEST
//==============================================================================
class aes_nist_test extends aes_plan_base_test;

    `uvm_component_utils(aes_nist_test)


    function new(
        string        name   = "aes_nist_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_nist_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b0;
        cfg.ready_mode   = 0;


        seq = aes_nist_seq::type_id::create(
            "seq"
        );


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            seq.sent_count,
            "aes_nist_test"
        );


        wait_for_scoreboard_idle();


        report_test_result(
            "aes_nist_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 3. ZERO TEST
//==============================================================================
class aes_zero_test extends aes_plan_base_test;

    `uvm_component_utils(aes_zero_test)


    function new(
        string        name   = "aes_zero_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_zero_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b0;
        cfg.ready_mode   = 0;


        seq = aes_zero_seq::type_id::create(
            "seq"
        );


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            seq.sent_count,
            "aes_zero_test"
        );


        wait_for_scoreboard_idle();


        report_test_result(
            "aes_zero_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 4. ONES TEST
//==============================================================================
class aes_ones_test extends aes_plan_base_test;

    `uvm_component_utils(aes_ones_test)


    function new(
        string        name   = "aes_ones_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_ones_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b0;
        cfg.ready_mode   = 0;


        seq = aes_ones_seq::type_id::create(
            "seq"
        );


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            seq.sent_count,
            "aes_ones_test"
        );


        wait_for_scoreboard_idle();


        report_test_result(
            "aes_ones_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 5. RANDOM TEST
//==============================================================================
class aes_random_test extends aes_plan_base_test;

    `uvm_component_utils(aes_random_test)


    function new(
        string        name   = "aes_random_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_plan_random_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b0;
        cfg.ready_mode   = 0;


        seq = aes_plan_random_seq::type_id::create(
            "seq"
        );


        seq.count = nitems;


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            nitems,
            "aes_random_test"
        );


        wait_for_scoreboard_idle();


        report_test_result(
            "aes_random_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 6. BACK-TO-BACK TEST
//==============================================================================
class aes_back_to_back_test extends aes_plan_base_test;

    `uvm_component_utils(aes_back_to_back_test)


    function new(
        string        name   = "aes_back_to_back_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_back_to_back_seq seq;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b1;
        cfg.ready_mode   = 0;


        seq = aes_back_to_back_seq::type_id::create(
            "seq"
        );


        seq.count = nitems;


        seq.start(
            env.agent.sequencer
        );


        wait_for_checked(
            nitems,
            "aes_back_to_back_test"
        );


        wait_for_scoreboard_idle();


        //--------------------------------------------------------------
        // Confirm that at least one pair of input transactions was
        // accepted on consecutive cycles.
        //--------------------------------------------------------------
        if (
            (nitems > 1) &&
            (env.scb.max_consecutive_accepts < 2)
        )
        begin

            env.scb.errors++;


            `uvm_error(
                "AES_NO_B2B",
                "Back-to-back test observed no consecutive input handshakes"
            )

        end


        report_test_result(
            "aes_back_to_back_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 7. BACKPRESSURE TEST
//
// Runs all four output-ready patterns:
//
// 0 = always ready
// 1 = alternating
// 2 = pseudo-random
// 3 = long stalls
//==============================================================================
class aes_backpressure_test extends aes_plan_base_test;

    `uvm_component_utils(aes_backpressure_test)


    function new(
        string        name   = "aes_backpressure_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_plan_random_seq seq;


        int unsigned target_checked;
        int unsigned mode;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b1;


        target_checked =
            env.scb.checked;


        //--------------------------------------------------------------
        // Test all output-ready modes
        //--------------------------------------------------------------
        for (
            mode = 0;
            mode <= 3;
            mode++
        )
        begin

            cfg.ready_mode = mode;


            `uvm_info(
                "AES_BACKPRESSURE_MODE",
                $sformatf(
                    "Starting out_ready mode %0d",
                    mode
                ),
                UVM_NONE
            )


            seq =
                aes_plan_random_seq::type_id::create(
                    $sformatf(
                        "seq_mode_%0d",
                        mode
                    )
                );


            seq.count = nitems;


            seq.start(
                env.agent.sequencer
            );


            target_checked += nitems;


            wait_for_checked(
                target_checked,
                $sformatf(
                    "aes_backpressure_test mode=%0d",
                    mode
                )
            );


            wait_for_scoreboard_idle();

        end


        report_test_result(
            "aes_backpressure_test"
        );


        phase.drop_objection(this);

    endtask


endclass



//==============================================================================
// 8. RESET TEST
//
// Reset is asserted only after ACTUAL accepted input handshakes.
//
// This guarantees reset occurs with traffic in the pipeline.
//==============================================================================
class aes_reset_test extends aes_plan_base_test;

    `uvm_component_utils(aes_reset_test)


    function new(
        string        name   = "aes_reset_test",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    task run_phase(uvm_phase phase);

        aes_plan_random_seq pre_seq;
        aes_plan_random_seq post_seq;


        int unsigned observed_accepts;
        int unsigned accepts_before_reset;


        phase.raise_objection(this);


        cfg.back_to_back = 1'b1;
        cfg.ready_mode   = 0;


        observed_accepts = 0;


        //--------------------------------------------------------------
        // Normally wait for four accepted transactions.
        //
        // If NITEMS < 4, use NITEMS.
        //--------------------------------------------------------------
        if (nitems < 4)
            accepts_before_reset = nitems;
        else
            accepts_before_reset = 4;


        //--------------------------------------------------------------
        // Pre-reset traffic
        //--------------------------------------------------------------
        pre_seq =
            aes_plan_random_seq::type_id::create(
                "pre_seq"
            );


        pre_seq.count = nitems;


        fork


            //----------------------------------------------------------
            // Traffic generator
            //----------------------------------------------------------
            pre_seq.start(
                env.agent.sequencer
            );


            //----------------------------------------------------------
            // Reset generator
            //----------------------------------------------------------
            begin

                wait (
                    cfg.vif.rst_n === 1'b1
                );


                //------------------------------------------------------
                // Count REAL accepted input transactions
                //------------------------------------------------------
                while (
                    observed_accepts <
                    accepts_before_reset
                )
                begin

                    @(posedge cfg.vif.clk);


                    if (
                        cfg.vif.rst_n    &&
                        cfg.vif.in_valid &&
                        cfg.vif.in_ready
                    )
                    begin

                        observed_accepts++;

                    end

                end


                //------------------------------------------------------
                // Assert reset away from active sampling edge
                //------------------------------------------------------
                @(negedge cfg.vif.clk);

                cfg.vif.rst_n <= 1'b0;


                //------------------------------------------------------
                // Hold reset
                //------------------------------------------------------
                repeat (2)
                    @(posedge cfg.vif.clk);


                //------------------------------------------------------
                // Release reset
                //------------------------------------------------------
                @(negedge cfg.vif.clk);

                cfg.vif.rst_n <= 1'b1;

            end


        join


        //--------------------------------------------------------------
        // Send clean post-reset traffic
        //--------------------------------------------------------------
        post_seq =
            aes_plan_random_seq::type_id::create(
                "post_seq"
            );


        post_seq.count = nitems;


        post_seq.start(
            env.agent.sequencer
        );


        //--------------------------------------------------------------
        // Wait until all surviving traffic is checked
        //--------------------------------------------------------------
        wait_for_scoreboard_idle();


        //--------------------------------------------------------------
        // Make sure reset actually discarded something.
        //--------------------------------------------------------------
        if (
            env.scb.discarded_on_reset == 0
        )
        begin

            env.scb.errors++;


            `uvm_error(
                "AES_RESET_NOT_EXERCISED",
                "Reset did not discard any in-flight accepted transaction"
            )

        end


        report_test_result(
            "aes_reset_test"
        );


        phase.drop_objection(this);

    endtask


endclass