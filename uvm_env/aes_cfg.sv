class aes_uvm_cfg extends uvm_object;

  `uvm_object_utils(aes_uvm_cfg)
  // 0 : always ready
  // 1 : alternating ready
  // 2 : pseudo-random ready
  // 3 : long deterministic stalls
  
  int unsigned ready_mode;
  bit		   back_to_back;
  int unsigned ready_seed;
  virtual aes_if vif;
  
  function new(string name = "aes_uvm_cfg");
    super.new(name);
	ready_mode = 0;
	back_to_back = 1'b1;
	ready_seed = 32'h1bad_f00d;
  endfunction
 
endclass