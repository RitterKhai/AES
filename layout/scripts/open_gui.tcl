source [file join [file dirname [info script]] common.tcl]
restore_stage $::env(ICC_GUI_STAGE)
puts "Inspect only; do not save modifications over a checkpoint. Close ICC GUI before running another stage."
