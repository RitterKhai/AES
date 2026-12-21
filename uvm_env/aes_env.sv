class aes_env extends uvm_env;
  `uvm_component_utils(aes_env)

  aes_agent      agent;
  aes_scoreboard scb;

  function new(string name = "aes_env", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    agent = aes_agent::type_id::create("agent", this);
    scb   = aes_scoreboard::type_id::create("scb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);

    agent.input_monitor.ap.connect(
      scb.input_fifo.analysis_export
    );

    agent.output_monitor.ap.connect(
      scb.output_fifo.analysis_export
    );
  endfunction

endclass
