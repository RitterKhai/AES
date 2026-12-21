class aes_input_monitor extends uvm_component;

    `uvm_component_utils(aes_input_monitor)


    virtual aes_if vif;

    uvm_analysis_port #(aes_txn) ap;

    longint unsigned cycle;


    function new(
        string        name   = "aes_input_monitor",
        uvm_component parent = null
    );

        super.new(name, parent);

        ap = new(
            "ap",
            this
        );

        cycle = 0;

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
                "aes_if was not supplied to aes_input_monitor"
            )

        end

    endfunction


    //==========================================================================
    // RUN
    //==========================================================================
    task run_phase(uvm_phase phase);

        aes_txn tr;


        forever begin

            @(posedge vif.clk);


            //--------------------------------------------------------------
            // Relative cycle counter
            //--------------------------------------------------------------
            if (!vif.rst_n)
                cycle = 0;
            else
                cycle++;


            //--------------------------------------------------------------
            // Input transaction accepted
            //--------------------------------------------------------------
            if (
                vif.rst_n   &&
                vif.in_valid &&
                vif.in_ready
            )
            begin

                tr = aes_txn::type_id::create(
                    "input_tr",
                    this
                );


                tr.data         = vif.in_data;
                tr.key          = vif.in_key;
                tr.decrypt      = vif.in_decrypt;
                tr.accept_cycle = cycle;


                ap.write(tr);

            end

        end

    endtask


endclass



//==============================================================================
// OUTPUT MONITOR
//==============================================================================
class aes_output_monitor extends uvm_component;

    `uvm_component_utils(aes_output_monitor)


    virtual aes_if vif;

    uvm_analysis_port #(aes_txn) ap;

    longint unsigned cycle;


    function new(
        string        name   = "aes_output_monitor",
        uvm_component parent = null
    );

        super.new(name, parent);

        ap = new(
            "ap",
            this
        );

        cycle = 0;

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
                "aes_if was not supplied to aes_output_monitor"
            )

        end

    endfunction


    //==========================================================================
    // RUN
    //==========================================================================
    task run_phase(uvm_phase phase);

        aes_txn tr;


        forever begin

            @(posedge vif.clk);


            //--------------------------------------------------------------
            // Relative cycle counter
            //--------------------------------------------------------------
            if (!vif.rst_n)
                cycle = 0;
            else
                cycle++;


            //--------------------------------------------------------------
            // Output transaction accepted
            //--------------------------------------------------------------
            if (
                vif.rst_n    &&
                vif.out_valid &&
                vif.out_ready
            )
            begin

                tr = aes_txn::type_id::create(
                    "output_tr",
                    this
                );


                tr.result       = vif.out_data;
                tr.echo_data    = vif.out_echo_data;
                tr.echo_key     = vif.out_echo_key;
                tr.output_cycle = cycle;


                ap.write(tr);

            end

        end

    endtask


endclass