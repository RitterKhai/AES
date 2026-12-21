class aes_scoreboard extends uvm_component;

    `uvm_component_utils(aes_scoreboard)


    uvm_tlm_analysis_fifo #(aes_txn) input_fifo;
    uvm_tlm_analysis_fifo #(aes_txn) output_fifo;


    int unsigned checked;
    int unsigned errors;

    int unsigned encrypt_checked;
    int unsigned decrypt_checked;


    longint unsigned min_latency;
    longint unsigned max_latency;


    int unsigned discarded_on_reset;

    int unsigned max_consecutive_accepts;
    int unsigned consecutive_accepts;

    longint unsigned last_accept_cycle;


    virtual aes_if vif;


    //==========================================================================
    // DATA CLASS
    //==========================================================================
    typedef enum int unsigned {

        AES_ZERO,
        AES_ONES,
        AES_SPARSE,
        AES_DENSE,
        AES_OTHER

    } aes_value_class_e;


    //==========================================================================
    // FUNCTIONAL COVERAGE
    //==========================================================================
    covergroup transaction_cg with function sample(

        bit              decrypt,
        int unsigned     data_class,
        int unsigned     key_class,
        longint unsigned latency,
        bit              echo_ok

    );

        option.per_instance = 1;


        //----------------------------------------------------------------------
        // Encrypt / decrypt
        //----------------------------------------------------------------------
        cp_operation : coverpoint decrypt {

            bins encrypt = {0};
            bins decrypt = {1};

        }


        //----------------------------------------------------------------------
        // Input data pattern
        //----------------------------------------------------------------------
        cp_data_class : coverpoint data_class {

            bins zero   = {AES_ZERO};
            bins ones   = {AES_ONES};
            bins sparse = {AES_SPARSE};
            bins dense  = {AES_DENSE};
            bins other  = {AES_OTHER};

        }


        //----------------------------------------------------------------------
        // Key pattern
        //----------------------------------------------------------------------
        cp_key_class : coverpoint key_class {

            bins zero   = {AES_ZERO};
            bins ones   = {AES_ONES};
            bins sparse = {AES_SPARSE};
            bins dense  = {AES_DENSE};
            bins other  = {AES_OTHER};

        }


        //----------------------------------------------------------------------
        // Latency
        //----------------------------------------------------------------------
        cp_latency : coverpoint latency {

            bins short     = {[0:10]};
            bins normal    = {[11:15]};
            bins long      = {[16:63]};
            bins very_long = {[64:$]};

        }


        //----------------------------------------------------------------------
        // Echo correctness
        //----------------------------------------------------------------------
        cp_echo_ok : coverpoint echo_ok {

            bins pass = {1};
            bins fail = {0};

        }


        //----------------------------------------------------------------------
        // Cross coverage
        //----------------------------------------------------------------------
        op_data_key :
            cross cp_operation,
                  cp_data_class,
                  cp_key_class;


    endgroup


    //==========================================================================
    // CONSTRUCTOR
    //==========================================================================
    function new(
        string        name   = "aes_scoreboard",
        uvm_component parent = null
    );

        super.new(name, parent);


        input_fifo = new(
            "input_fifo",
            this
        );


        output_fifo = new(
            "output_fifo",
            this
        );


        checked         = 0;
        errors          = 0;

        encrypt_checked = 0;
        decrypt_checked = 0;


        min_latency = '1;
        max_latency = 0;


        discarded_on_reset = 0;


        max_consecutive_accepts = 0;
        consecutive_accepts     = 0;

        last_accept_cycle = '1;


        transaction_cg = new;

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
                "aes_if was not supplied to aes_scoreboard"
            )

        end

    endfunction


    //==========================================================================
    // CLASSIFY VALUE
    //==========================================================================
    function automatic aes_value_class_e classify_value(

        input logic [127:0] value

    );

        int unsigned ones;


        if (value === '0)
            return AES_ZERO;


        if (value === {128{1'b1}})
            return AES_ONES;


        ones = $countones(value);


        if (ones <= 8)
            return AES_SPARSE;


        if (ones >= 120)
            return AES_DENSE;


        return AES_OTHER;

    endfunction


    //==========================================================================
    // SCOREBOARD IDLE
    //==========================================================================
    function bit is_idle();

        return (
            (input_fifo.used()  == 0) &&
            (output_fifo.used() == 0)
        );

    endfunction


    //==========================================================================
    // RESET FLUSH
    //
    // Input transactions which were accepted before reset but did not receive
    // an output are intentionally discarded.
    //==========================================================================
    task flush_on_reset();

        aes_txn tr;


        //----------------------------------------------------------------------
        // Count discarded accepted inputs
        //----------------------------------------------------------------------
        while (input_fifo.try_get(tr))
            discarded_on_reset++;


        //----------------------------------------------------------------------
        // Remove stale output entries
        //----------------------------------------------------------------------
        while (output_fifo.try_get(tr)) begin
        end


        //----------------------------------------------------------------------
        // New back-to-back measurement epoch after reset
        //----------------------------------------------------------------------
        consecutive_accepts = 0;
        last_accept_cycle   = '1;

    endtask


    //==========================================================================
    // RUN
    //==========================================================================
    task run_phase(uvm_phase phase);

        aes_txn in_tr;
        aes_txn out_tr;


        aes_ref_pkg::rndarr_t unused_rounds;


        logic [127:0] expected;


        string op_name;
        string case_result;


        bit data_ok;
        bit echo_ok;


        longint unsigned latency;


        forever begin

            @(posedge vif.clk);


            //--------------------------------------------------------------
            // RESET
            //--------------------------------------------------------------
            if (!vif.rst_n) begin

                flush_on_reset();

            end


            //--------------------------------------------------------------
            // Pair one input and one output
            //
            // DUT is strictly in-order.
            //--------------------------------------------------------------
            else if (
                (input_fifo.used()  != 0) &&
                (output_fifo.used() != 0)
            )
            begin


                void'(
                    input_fifo.try_get(in_tr)
                );


                void'(
                    output_fifo.try_get(out_tr)
                );


                //----------------------------------------------------------
                // Back-to-back accounting
                //----------------------------------------------------------
                if (
                    (last_accept_cycle != '1) &&
                    (in_tr.accept_cycle == (last_accept_cycle + 1))
                )
                begin

                    consecutive_accepts++;

                end
                else begin

                    consecutive_accepts = 1;

                end


                if (
                    consecutive_accepts >
                    max_consecutive_accepts
                )
                begin

                    max_consecutive_accepts =
                        consecutive_accepts;

                end


                last_accept_cycle =
                    in_tr.accept_cycle;


                //----------------------------------------------------------
                // Reference model
                //----------------------------------------------------------
                if (in_tr.decrypt) begin

                    op_name = "DECRYPT";

                    decrypt_checked++;


                    aes_ref_pkg::ref_decrypt(

                        {128'b0, in_tr.key},
                        128,
                        in_tr.data,
                        unused_rounds,
                        expected

                    );

                end


                else begin

                    op_name = "ENCRYPT";

                    encrypt_checked++;


                    aes_ref_pkg::ref_encrypt(

                        {128'b0, in_tr.key},
                        128,
                        in_tr.data,
                        unused_rounds,
                        expected

                    );

                end


                checked++;


                //----------------------------------------------------------
                // Latency
                //----------------------------------------------------------
                if (
                    out_tr.output_cycle <
                    in_tr.accept_cycle
                )
                begin

                    errors++;


                    `uvm_error(
                        "AES_LATENCY",
                        "Output cycle precedes input acceptance"
                    )


                    latency = 0;

                end


                else begin

                    latency =
                        out_tr.output_cycle -
                        in_tr.accept_cycle;


                    if (latency < min_latency)
                        min_latency = latency;


                    if (latency > max_latency)
                        max_latency = latency;

                end


                //----------------------------------------------------------
                // Data compare
                //----------------------------------------------------------
                data_ok =
                    (out_tr.result === expected);


                //----------------------------------------------------------
                // Echo alignment compare
                //----------------------------------------------------------
                echo_ok =
                    (
                        (out_tr.echo_data === in_tr.data) &&
                        (out_tr.echo_key  === in_tr.key)
                    );


                //----------------------------------------------------------
                // Case result
                //----------------------------------------------------------
                if (data_ok && echo_ok)
                    case_result = "PASS";
                else
                    case_result = "FAIL";


                //----------------------------------------------------------
                // Log every transaction
                //----------------------------------------------------------
                `uvm_info(
                    "AES_CASE",
                    $sformatf(
                        "CASE=%0d OP=%s DATA_IN=%032h KEY=%032h DATA_OUT=%032h ACTUAL=%032h EXPECTED=%032h LATENCY=%0d RESULT=%s",
                        checked,
                        op_name,
                        in_tr.data,
                        in_tr.key,
                        out_tr.result,
                        out_tr.result,
                        expected,
                        latency,
                        case_result
                    ),
                    UVM_NONE
                )


                //----------------------------------------------------------
                // AES mismatch
                //----------------------------------------------------------
                if (!data_ok) begin

                    errors++;


                    `uvm_error(
                        "AES_MISMATCH",
                        $sformatf(
                            "CASE=%0d %s mismatch: input=%032h key=%032h expected=%032h actual=%032h",
                            checked,
                            op_name,
                            in_tr.data,
                            in_tr.key,
                            expected,
                            out_tr.result
                        )
                    )

                end


                //----------------------------------------------------------
                // Pipeline alignment mismatch
                //----------------------------------------------------------
                if (!echo_ok) begin

                    errors++;


                    `uvm_error(
                        "AES_ECHO",
                        $sformatf(
                            "CASE=%0d %s echo mismatch: expected data/key=%032h/%032h actual=%032h/%032h",
                            checked,
                            op_name,
                            in_tr.data,
                            in_tr.key,
                            out_tr.echo_data,
                            out_tr.echo_key
                        )
                    )

                end


                //----------------------------------------------------------
                // Coverage
                //----------------------------------------------------------
                transaction_cg.sample(

                    in_tr.decrypt,

                    classify_value(
                        in_tr.data
                    ),

                    classify_value(
                        in_tr.key
                    ),

                    latency,

                    echo_ok

                );

            end

        end

    endtask


    //==========================================================================
    // CHECK
    //==========================================================================
    function void check_phase(uvm_phase phase);

        super.check_phase(phase);


        if (!is_idle()) begin

            errors++;


            `uvm_error(
                "AES_PENDING",
                $sformatf(
                    "Unmatched transactions: input=%0d output=%0d",
                    input_fifo.used(),
                    output_fifo.used()
                )
            )

        end

    endfunction


    //==========================================================================
    // REPORT
    //==========================================================================
    function void report_phase(uvm_phase phase);

        super.report_phase(phase);


        //----------------------------------------------------------------------
        // Main summary
        //----------------------------------------------------------------------
        `uvm_info(
            "AES_SUMMARY",
            $sformatf(
                "checked=%0d encrypt=%0d decrypt=%0d errors=%0d",
                checked,
                encrypt_checked,
                decrypt_checked,
                errors
            ),
            UVM_NONE
        )


        //----------------------------------------------------------------------
        // Coverage + latency
        //----------------------------------------------------------------------
        if (checked != 0) begin

            `uvm_info(
                "AES_COVERAGE",
                $sformatf(
                    "functional=%0.2f%% latency_min=%0d latency_max=%0d",
                    transaction_cg.get_inst_coverage(),
                    min_latency,
                    max_latency
                ),
                UVM_NONE
            )

        end


        //----------------------------------------------------------------------
        // Protocol / reset accounting
        //----------------------------------------------------------------------
        `uvm_info(
            "AES_ACCOUNTING",
            $sformatf(
                "checked=%0d discarded_on_reset=%0d max_consecutive_accepts=%0d pending_in=%0d pending_out=%0d",
                checked,
                discarded_on_reset,
                max_consecutive_accepts,
                input_fifo.used(),
                output_fifo.used()
            ),
            UVM_NONE
        )

    endfunction


endclass