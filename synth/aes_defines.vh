// One synthesis configuration.
//
//   AES_MODE      "ENCRYPT" or "DECRYPT"
//   AES_KEY_BITS  128, 192, or 256
//
// This file is the only place that choice is made. aes_synth_top includes
// it and passes the two macros to aes_top, so the elaborated key ports are
// a fixed width and the tool does not need a string parameter on the
// command line.
//
// Read aes_synth_top.sv together with aes_top.sv and every leaf under
// encrypt/ and decrypt/. The generate case names all six cores; unselected
// bodies are not elaborated, but the modules still have to be visible.

`ifndef AES_DEFINES_VH
`define AES_DEFINES_VH

`define AES_MODE     "ENCRYPT"
`define AES_KEY_BITS 128

`endif
