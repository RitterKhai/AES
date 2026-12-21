# =============================================================================
# Cadence Genus Makefile - AES-128 runtime encrypt/decrypt
# =============================================================================

SHELL := /bin/bash

SYNTH_DIR   := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
PROJECT_ROOT:= $(abspath $(SYNTH_DIR)/..)

GENUS_BIN ?= /tools/eda/cadence/GENUS211/bin/genus
LIB_FILE  ?= /tools/eda/pdks/cadence/gpdk045/gsclib045_all_v4.7/gsclib045/timing/slow_vdd1v2_basicCells.lib

# Default top preserves the current verified interface.
# For realistic product PPA without echo/debug ports:
#   make run TOP=aes_ppa_top
TOP ?= aes_synth_top

CLOCK_PERIOD_NS      ?= 10.000
CLOCK_UNCERTAINTY_NS ?= 0.050
IO_DELAY_FRAC        ?= 0.20
INPUT_TRANSITION_NS  ?= 0.100
OUTPUT_LOAD_PF       ?= 0.050

GENERIC_EFFORT ?= medium
MAP_EFFORT     ?= medium
OPT_EFFORT     ?= high

TCL_SCRIPT := $(SYNTH_DIR)/run_synth.tcl
SOURCE_LIST:= $(SYNTH_DIR)/rtl_sources.list

.PHONY: all run gui check clean show-config

all: run

show-config:
	@echo "PROJECT_ROOT         = $(PROJECT_ROOT)"
	@echo "GENUS_BIN            = $(GENUS_BIN)"
	@echo "LIB_FILE             = $(LIB_FILE)"
	@echo "TOP                  = $(TOP)"
	@echo "CLOCK_PERIOD_NS      = $(CLOCK_PERIOD_NS)"
	@echo "CLOCK_UNCERTAINTY_NS = $(CLOCK_UNCERTAINTY_NS)"
	@echo "IO_DELAY_FRAC        = $(IO_DELAY_FRAC)"
	@echo "GENERIC_EFFORT       = $(GENERIC_EFFORT)"
	@echo "MAP_EFFORT           = $(MAP_EFFORT)"
	@echo "OPT_EFFORT           = $(OPT_EFFORT)"

check:
	@test -x "$(GENUS_BIN)" || { echo "ERROR: Genus binary not executable: $(GENUS_BIN)"; exit 1; }
	@test -f "$(LIB_FILE)"  || { echo "ERROR: Liberty file not found: $(LIB_FILE)"; exit 1; }
	@test -f "$(SOURCE_LIST)" || { echo "ERROR: Source list missing: $(SOURCE_LIST)"; exit 1; }
	@missing=0; \
	while IFS= read -r f || [[ -n "$$f" ]]; do \
		f="$${f%%[$$'\r\n']}"; \
		[[ -z "$$f" || "$$f" == \#* ]] && continue; \
		if [[ ! -f "$(PROJECT_ROOT)/$$f" ]]; then \
			echo "ERROR: Missing RTL: $(PROJECT_ROOT)/$$f"; \
			missing=1; \
		fi; \
	done < "$(SOURCE_LIST)"; \
	[[ $$missing -eq 0 ]] || exit 1
	@echo "CHECK PASS: tool, library, constraints and RTL source tree are present."

run: check
	@mkdir -p "$(SYNTH_DIR)/reports" "$(SYNTH_DIR)/outputs" "$(SYNTH_DIR)/logs"
	@echo "Running Genus synthesis for TOP=$(TOP)"
	@cd "$(SYNTH_DIR)" && \
	LIB_FILE="$(LIB_FILE)" \
	DESIGN_NAME="$(TOP)" \
	CLOCK_PERIOD_NS="$(CLOCK_PERIOD_NS)" \
	CLOCK_UNCERTAINTY_NS="$(CLOCK_UNCERTAINTY_NS)" \
	IO_DELAY_FRAC="$(IO_DELAY_FRAC)" \
	INPUT_TRANSITION_NS="$(INPUT_TRANSITION_NS)" \
	OUTPUT_LOAD_PF="$(OUTPUT_LOAD_PF)" \
	GENERIC_EFFORT="$(GENERIC_EFFORT)" \
	MAP_EFFORT="$(MAP_EFFORT)" \
	OPT_EFFORT="$(OPT_EFFORT)" \
	"$(GENUS_BIN)" -files "$(TCL_SCRIPT)" -log "logs/synth_$(TOP).log"

gui: check
	@mkdir -p "$(SYNTH_DIR)/reports" "$(SYNTH_DIR)/outputs" "$(SYNTH_DIR)/logs"
	@cd "$(SYNTH_DIR)" && \
	LIB_FILE="$(LIB_FILE)" \
	DESIGN_NAME="$(TOP)" \
	CLOCK_PERIOD_NS="$(CLOCK_PERIOD_NS)" \
	CLOCK_UNCERTAINTY_NS="$(CLOCK_UNCERTAINTY_NS)" \
	IO_DELAY_FRAC="$(IO_DELAY_FRAC)" \
	INPUT_TRANSITION_NS="$(INPUT_TRANSITION_NS)" \
	OUTPUT_LOAD_PF="$(OUTPUT_LOAD_PF)" \
	GENERIC_EFFORT="$(GENERIC_EFFORT)" \
	MAP_EFFORT="$(MAP_EFFORT)" \
	OPT_EFFORT="$(OPT_EFFORT)" \
	"$(GENUS_BIN)" -gui -files "$(TCL_SCRIPT)" -log "logs/synth_$(TOP)_gui.log"

clean:
	@rm -rf "$(SYNTH_DIR)/reports" "$(SYNTH_DIR)/outputs" "$(SYNTH_DIR)/logs"
	@rm -rf "$(SYNTH_DIR)"/genus.cmd* "$(SYNTH_DIR)"/genus.log* "$(SYNTH_DIR)"/.cadence*
	@echo "Cleaned synthesis-generated files."
