class aes_agent extends uvm_agent;

    `uvm_component_utils(aes_agent)

    aes_sequencer      sequencer;
    aes_driver         driver;
    aes_input_monitor  input_monitor;
    aes_output_monitor output_monitor;

    function new(string name = "aes_agent",
                 uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        input_monitor = aes_input_monitor::type_id::create("input_monitor", this);
        output_monitor = aes_output_monitor::type_id::create("output_monitor", this);

        if (is_active == UVM_ACTIVE) begin
            sequencer = aes_sequencer::type_id::create("sequencer", this);
            driver    = aes_driver::type_id::create("driver", this);
        end
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);

        if (is_active == UVM_ACTIVE)
            driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction

endclass
