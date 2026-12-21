`timescale 1ns/1ps


module tb_aes_uvm;


    import uvm_pkg::*;
    import uvm_aes_pkg::*;


    //==========================================================================
    // CLOCK
    //==========================================================================
    logic clk = 1'b0;


    always #5 clk = ~clk;


    //==========================================================================
    // FSDB
    //==========================================================================
    string fsdb_file;


    //==========================================================================
    // INTERFACE
    //==========================================================================
    aes_if aes_vif(clk);


    //==========================================================================
    // COMMON UVM CONFIGURATION
    //==========================================================================
    aes_uvm_cfg aes_cfg;


    //==========================================================================
    // DUT
    //
    // in_decrypt = 0 : ENCRYPT
    // in_decrypt = 1 : DECRYPT
    //==========================================================================
    aes_top dut (

        .clk           (aes_vif.clk),
        .rst_n         (aes_vif.rst_n),

        .in_valid      (aes_vif.in_valid),
        .in_ready      (aes_vif.in_ready),

        .in_data       (aes_vif.in_data),
        .in_key        (aes_vif.in_key),

        .in_decrypt    (aes_vif.in_decrypt),

        .out_valid     (aes_vif.out_valid),
        .out_ready     (aes_vif.out_ready),

        .out_data      (aes_vif.out_data),

        .out_echo_data (aes_vif.out_echo_data),
        .out_echo_key  (aes_vif.out_echo_key)

    );


    //==========================================================================
    // PROTOCOL ASSERTIONS
    //==========================================================================


    //--------------------------------------------------------------------------
    // INPUT MUST REMAIN STABLE WHILE STALLED
    //--------------------------------------------------------------------------
    property p_input_stable_while_stalled;

        @(posedge clk)
        disable iff (!aes_vif.rst_n)

        (
            aes_vif.in_valid &&
            !aes_vif.in_ready
        )

        |=>

        (
            aes_vif.in_valid &&

            $stable(
                aes_vif.in_data
            ) &&

            $stable(
                aes_vif.in_key
            ) &&

            $stable(
                aes_vif.in_decrypt
            )
        );

    endproperty


    //--------------------------------------------------------------------------
    // OUTPUT MUST REMAIN STABLE WHILE STALLED
    //--------------------------------------------------------------------------
    property p_output_stable_while_stalled;

        @(posedge clk)
        disable iff (!aes_vif.rst_n)

        (
            aes_vif.out_valid &&
            !aes_vif.out_ready
        )

        |=>

        (
            aes_vif.out_valid &&

            $stable(
                aes_vif.out_data
            ) &&

            $stable(
                aes_vif.out_echo_data
            ) &&

            $stable(
                aes_vif.out_echo_key
            )
        );

    endproperty


    //--------------------------------------------------------------------------
    // Assertions
    //--------------------------------------------------------------------------
    assert property (
        p_input_stable_while_stalled
    )
    else
        $fatal(
            1,
            "AES input changed while stalled"
        );


    assert property (
        p_output_stable_while_stalled
    )
    else
        $fatal(
            1,
            "AES output changed while stalled"
        );


    //--------------------------------------------------------------------------
    // No valid output during reset
    //--------------------------------------------------------------------------
    assert property (

        @(posedge clk)

        !aes_vif.rst_n

        |->

        !aes_vif.out_valid

    )
    else
        $fatal(
            1,
            "AES output valid during reset"
        );


    //--------------------------------------------------------------------------
    // No X/Z accepted at input
    //--------------------------------------------------------------------------
    assert property (

        @(posedge clk)

        disable iff (!aes_vif.rst_n)

        (
            aes_vif.in_valid &&
            aes_vif.in_ready
        )

        |->

        (
            !$isunknown(
                {
                    aes_vif.in_data,
                    aes_vif.in_key,
                    aes_vif.in_decrypt
                }
            )
        )

    )
    else
        $fatal(
            1,
            "AES accepted X/Z input"
        );


    //--------------------------------------------------------------------------
    // No X/Z accepted at output
    //--------------------------------------------------------------------------
    assert property (

        @(posedge clk)

        disable iff (!aes_vif.rst_n)

        (
            aes_vif.out_valid &&
            aes_vif.out_ready
        )

        |->

        (
            !$isunknown(
                {
                    aes_vif.out_data,
                    aes_vif.out_echo_data,
                    aes_vif.out_echo_key
                }
            )
        )

    )
    else
        $fatal(
            1,
            "AES produced X/Z output on handshake"
        );


    //==========================================================================
    // FSDB
    //==========================================================================
    initial begin


        if (
            !$value$plusargs(
                "FSDBFILE=%s",
                fsdb_file
            )
        )
        begin

            fsdb_file =
                "aes128_combined.fsdb";

        end


        $display(
            "FSDB WAVEFORM FILE: %s",
            fsdb_file
        );


        $fsdbDumpfile(
            fsdb_file
        );


        $fsdbDumpvars(
            0,
            tb_aes_uvm
        );


    end


    //==========================================================================
    // INITIAL RESET
    //==========================================================================
    initial begin


        aes_vif.rst_n = 1'b0;


        repeat (3)
            @(posedge clk);


        aes_vif.rst_n = 1'b1;


    end


    //==========================================================================
    // UVM CONFIGURATION
    //==========================================================================
    initial begin


        //----------------------------------------------------------------------
        // Global UVM timeout
        //----------------------------------------------------------------------
        uvm_top.set_timeout(
            1ms,
            1
        );


        //----------------------------------------------------------------------
        // Give interface to:
        //
        // driver
        // input monitor
        // output monitor
        //----------------------------------------------------------------------
        uvm_config_db#(virtual aes_if)::set(

            null,

            "uvm_test_top.env.agent*",

            "vif",

            aes_vif

        );


        //----------------------------------------------------------------------
        // IMPORTANT:
        //
        // Scoreboard now needs vif so that it can detect reset and flush
        // aborted expected transactions.
        //----------------------------------------------------------------------
        uvm_config_db#(virtual aes_if)::set(

            null,

            "uvm_test_top.env.scb",

            "vif",

            aes_vif

        );


        //----------------------------------------------------------------------
        // Create configuration object
        //----------------------------------------------------------------------
        aes_cfg =
            new(
                "aes_cfg"
            );


        aes_cfg.vif =
            aes_vif;


        //----------------------------------------------------------------------
        // Optional command-line overrides
        //----------------------------------------------------------------------
        void'(
            $value$plusargs(
                "READY_MODE=%d",
                aes_cfg.ready_mode
            )
        );


        void'(
            $value$plusargs(
                "B2B=%d",
                aes_cfg.back_to_back
            )
        );


        //----------------------------------------------------------------------
        // Test gets configuration
        //----------------------------------------------------------------------
        uvm_config_db#(aes_uvm_cfg)::set(

            null,

            "uvm_test_top",

            "cfg",

            aes_cfg

        );


        //----------------------------------------------------------------------
        // Driver gets configuration
        //----------------------------------------------------------------------
        uvm_config_db#(aes_uvm_cfg)::set(

            null,

            "uvm_test_top.env.agent*",

            "cfg",

            aes_cfg

        );


        //----------------------------------------------------------------------
        // Test selected using:
        //
        // +UVM_TESTNAME=<test>
        //----------------------------------------------------------------------
        run_test();


    end


endmodule