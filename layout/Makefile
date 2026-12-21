SHELL := /bin/bash
.DEFAULT_GOAL := help
.PHONY: help inventory import init floorplan power place placement cts route route_base route_fix maxcap_eco close_route finish check export full reroute resume status gui
help:
	@echo 'make full: fresh import -> floorplan -> power -> place -> CTS -> route closure -> finish -> check -> export'
	@echo 'make reroute: restore the existing CTS checkpoint -> route closure -> finish -> check -> export'
	@echo 'make resume: use the accepted route checkpoint if available -> finish -> check -> export'
	@echo 'make route: baseline route + conditional route_fix; other targets run one stage.'
	@echo 'make close_route: resume automatic repair from an existing route or route_fix.'
	@echo 'make maxcap_eco: replay the reviewed XNOR sizing ECO from the original 0-DRC checkpoint.'
	@echo 'Optional: make route_base; make route_fix; make gui STAGE=route_fix; make place AES_PLACE_CONGESTION=0'
inventory:
	bash find_physical_libs.sh
init: import
placement: place
import floorplan power place cts route_fix finish check export:
	bash run_step.sh $@
route:
	bash run_route_auto.sh
route_base:
	bash run_step.sh route
maxcap_eco:
	AES_ROUTE_FIX_MODE=maxcap_size bash run_step.sh route_fix
close_route full reroute resume:
	bash run_layout.sh $@
status:
	@for s in import floorplan power place cts route route_fix finish check export; do if [ -s checkpoints_nangate45/$$s.ckpt ]; then echo "$$s: checkpoint available (not signoff)"; else echo "$$s: pending"; fi; done
STAGE ?= floorplan
gui:
	bash open_gui.sh $(STAGE)
