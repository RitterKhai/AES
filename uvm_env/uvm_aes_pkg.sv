package uvm_aes_pkg;

    import uvm_pkg::*;
    import aes_ref_pkg::*;

    `include "uvm_macros.svh"

    `include "aes_txn.sv"
	`include "aes_cfg.sv"
    `include "aes_sequencer.sv"
    `include "aes_driver.sv"
    `include "aes_monitor.sv"
    `include "aes_agent.sv"
    `include "aes_scoreboard.sv"
    `include "aes_env.sv"

    // Existing combined AES-128 sequences/test.
    `include "aes_sequences.sv"
    `include "aes_test.sv"

    // New tests from AES_UVM_Enviroment.docx.
    // Sequence file must be included before the test file.
    `include "aes_plan_sequences.sv"
    `include "aes_plan_tests.sv"

endpackage
