# AES-128 / ICC classic L-2016.03-SP1 / Nangate45 (lecturer's lab kit).
# Paths set by launcher; no auto-discovery of other technology libraries.
set LAYOUT_ROOT [file dirname [file normalize [info script]]]
set PROJECT_ROOT [file dirname $LAYOUT_ROOT]
set TOP_NAME aes_top
set PDK [file join $::env(HOME) PDK_Nangate45 icc_lab]
if {[info exists ::env(NANGATE_PDK)] && $::env(NANGATE_PDK) ne ""} {set PDK [file normalize $::env(NANGATE_PDK)]}
set LIB_DB $PDK/logical_lib/NangateOpenCellLibrary_typical.db
set LIB_NAME NangateOpenCellLibrary_typ
set MW_REF $PDK/physical_lib/NangateOpenCellLibrary
set TECH_FILE $PDK/tech/NangateOpenCellLibrary.tf
set TLU_MAX $PDK/tluplus/NangateOpenCellLibrary.tluplus
set TECH2ITF_MAP $PDK/tluplus/NangateOpenCellLibrary.map
set GDS_MAP $PDK/tech/macro.map
set SYNTH_OUT $PROJECT_ROOT/synth/outputs_nangate45
set NETLIST $SYNTH_OUT/aes_top_synth.netlist.v
set SDC $SYNTH_OUT/aes_top_synth.sdc
# Accepted synthesis run: prevent accidental use of old or mixed outputs.
set EXPECT_DB 36218b28bf4146770df4eec400c3466da74ade6999af1252703fc8902768c606
set EXPECT_NETLIST 91f3dafdbd8eef4721d01fc3491b8ae927b4543ac38421d25a96a987d205f8b7
set EXPECT_SDC e34d3750d419414d2bda538c8ed432f0e3ca4c3c24c959336a1644b72dce345a
# Active Util45 floorplan for the verified AES routing checkpoint.
set CORE_UTIL 0.45
# Optional experimental override; use the same value for every stage.
if {[info exists ::env(AES_CORE_UTIL)]} {set CORE_UTIL $::env(AES_CORE_UTIL)}
if {![string is double -strict $CORE_UTIL] || !($CORE_UTIL > 0.0 && $CORE_UTIL < 1.0)} {error "AES_CORE_UTIL must be a fraction between 0 and 1"}
set CORE_UTIL [format %.6f $CORE_UTIL]
set CORE_ASPECT 1.0
# 30 um allows two 8 um rings + offset; not the final die margin.
set IO_MARGIN 30.0
set PG_VOLTAGE 1.1
# Initial PNS planning budget in mW; placeholder, not a measured power result.
set PG_BUDGET_MW 100.0
set PG_RING_WIDTH 8.0
set PG_RING_OFFSET 3.0
set PG_STRAP_WIDTH 4.0
set PG_MIN_STRAPS 10
set PG_MAX_STRAPS 24
set PG_H_LAYER metal5
set PG_V_LAYER metal4
set CTS_REFS {CLKBUF_X1 CLKBUF_X2 CLKBUF_X3 BUF_X4 BUF_X8 BUF_X16 BUF_X32}
set FILLERS {FILLCELL_X32 FILLCELL_X16 FILLCELL_X8 FILLCELL_X4 FILLCELL_X2 FILLCELL_X1}
# Optional finishing stage is separate from routing; no pad ring or macro assumed.
# ICV-compatible decks not supplied; no Calibre commands and no signoff claim.
