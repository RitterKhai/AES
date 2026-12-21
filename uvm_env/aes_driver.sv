class aes_driver extends uvm_driver #(aes_txn);

    `uvm_component_utils(aes_driver)

    virtual aes_if vif;
    aes_uvm_cfg    cfg;


    function new(
        string        name   = "aes_driver",
        uvm_component parent = null
    );

        super.new(name, parent);

    endfunction


    //==========================================================================
    // BUILD
    //==========================================================================
    function void build_phase(uvm_phase phase);

        super.build_phase(phase);

        if (!uvm_config_db#(virtual aes_if)::get(
                this,
                "",
                "vif",
                vif
            ))
        begin
            `uvm_fatal(
                "NOVIF",
                "aes_if was not supplied to aes_driver"
            )
        end


        if (!uvm_config_db#(aes_uvm_cfg)::get(
                this,
                "",
                "cfg",
                cfg
            ))
        begin
            `uvm_fatal(
                "NOCFG",
                "aes_uvm_cfg was not supplied to aes_driver"
            )
        end

    endfunction


    //==========================================================================
    // RUN
    //==========================================================================
    task run_phase(uvm_phase phase);

        aes_txn req;

        bit have_req;


        //----------------------------------------------------------------------
        // Initial values
        //----------------------------------------------------------------------
        vif.in_valid   <= 1'b0;
        vif.in_data    <= '0;
        vif.in_key     <= '0;
        vif.in_decrypt <= 1'b0;

        vif.out_ready  <= 1'b1;


        //----------------------------------------------------------------------
        // Output ready generation
        //----------------------------------------------------------------------
        fork

            drive_ready();

        join_none


        //----------------------------------------------------------------------
        // Wait for initial reset release
        //----------------------------------------------------------------------
        wait (vif.rst_n === 1'b1);

        have_req = 1'b0;
        req      = null;


        //----------------------------------------------------------------------
        // Main input driver
        //----------------------------------------------------------------------
        forever begin

            //--------------------------------------------------------------
            // Get request
            //--------------------------------------------------------------
            if (!have_req)
                seq_item_port.get_next_item(req);


            have_req = 1'b0;


            //--------------------------------------------------------------
            // Drive request before DUT sampling edge
            //--------------------------------------------------------------
            @(negedge vif.clk);

            vif.in_valid   <= 1'b1;
            vif.in_data    <= req.data;
            vif.in_key     <= req.key;
            vif.in_decrypt <= req.decrypt;


            //--------------------------------------------------------------
            // Hold request until accepted
            //--------------------------------------------------------------
            forever begin

                @(posedge vif.clk);


                //----------------------------------------------------------
                // Reset occurred before this request was accepted.
                //
                // The request must NOT be reported done.
                // Replay it after reset.
                //----------------------------------------------------------
                if (!vif.rst_n) begin

                    vif.in_valid <= 1'b0;


                    wait (vif.rst_n === 1'b1);


                    @(negedge vif.clk);

                    vif.in_valid   <= 1'b1;
                    vif.in_data    <= req.data;
                    vif.in_key     <= req.key;
                    vif.in_decrypt <= req.decrypt;

                end


                //----------------------------------------------------------
                // Transaction accepted
                //----------------------------------------------------------
                else if (vif.in_ready) begin

                    break;

                end

            end


            //--------------------------------------------------------------
            // Current transaction completed
            //--------------------------------------------------------------
            seq_item_port.item_done();


            //--------------------------------------------------------------
            // BACK-TO-BACK MODE
            //
            // Try to get the next transaction immediately.
            //
            // If another item exists:
            //      keep in_valid asserted
            //
            // and change data/key/mode at the next negedge.
            //
            // This allows:
            //
            //      accept transaction N   at cycle X
            //      accept transaction N+1 at cycle X+1
            //--------------------------------------------------------------
            if (cfg.back_to_back) begin

                req = null;


                //----------------------------------------------------------
                // Allow sequence to advance after item_done()
                //----------------------------------------------------------
                #0;


                seq_item_port.try_next_item(req);


                if (req != null) begin

                    have_req = 1'b1;

                end
                else begin

                    //------------------------------------------------------
                    // No next item available.
                    // Stop asserting valid.
                    //------------------------------------------------------
                    @(negedge vif.clk);

                    vif.in_valid <= 1'b0;

                end

            end


            //--------------------------------------------------------------
            // NORMAL MODE
            //
            // Force one valid-low gap between transactions.
            //--------------------------------------------------------------
            else begin

                @(negedge vif.clk);

                vif.in_valid <= 1'b0;

            end

        end

    endtask


    //==========================================================================
    // OUTPUT READY DRIVER
    //
    // ready_mode:
    //
    // 0 : always ready
    // 1 : alternating ready
    // 2 : deterministic pseudo-random ready
    // 3 : long deterministic stalls
    //==========================================================================
    task drive_ready();

        int unsigned n;
        int unsigned prng;


        n = 0;


        if (cfg.ready_seed == 0)
            prng = 32'h1bad_f00d;
        else
            prng = cfg.ready_seed;


        forever begin

            @(negedge vif.clk);


            //--------------------------------------------------------------
            // During reset keep output ready high.
            //--------------------------------------------------------------
            if (!vif.rst_n) begin

                vif.out_ready <= 1'b1;

            end


            else begin

                case (cfg.ready_mode)


                    //------------------------------------------------------
                    // 0 : Always ready
                    //------------------------------------------------------
                    0: begin

                        vif.out_ready <= 1'b1;

                    end


                    //------------------------------------------------------
                    // 1 : Alternating
                    //
                    // 0 1 0 1 0 1 ...
                    //------------------------------------------------------
                    1: begin

                        vif.out_ready <= n[0];

                    end


                    //------------------------------------------------------
                    // 2 : Deterministic pseudo-random
                    //
                    // xorshift32
                    //------------------------------------------------------
                    2: begin

                        prng = prng ^ (prng << 13);
                        prng = prng ^ (prng >> 17);
                        prng = prng ^ (prng << 5);

                        vif.out_ready <= prng[0];

                    end


                    //------------------------------------------------------
                    // 3 : Long deterministic stalls
                    //
                    // 5 cycles stall
                    // 4 cycles ready
                    //------------------------------------------------------
                    3: begin

                        vif.out_ready <= ((n % 9) >= 5);

                    end


                    //------------------------------------------------------
                    // Invalid mode
                    //------------------------------------------------------
                    default: begin

                        vif.out_ready <= 1'b1;

                        `uvm_error(
                            "BAD_READY_MODE",
                            $sformatf(
                                "Unsupported ready_mode=%0d",
                                cfg.ready_mode
                            )
                        )

                    end

                endcase

            end


            n++;

        end

    endtask


endclass