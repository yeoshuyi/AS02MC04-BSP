# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Top-level entry points. Hardware targets talk to the board over JTAG via Vivado hw_server.

SHELL := /bin/bash

VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
JTAG_SERIAL     ?=
JTAG_FREQ       ?= 6000000
export JTAG_SERIAL JTAG_FREQ

VIVADO_BATCH = bash -c 'source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace -source "$$0"'

SV_SOURCES := $(shell find lib examples -name '*.sv' -not -path '*/build/*' 2>/dev/null)

.PHONY: help hw-scan device-info lint lint-tcl lint-sv

help:
	@echo "make hw-scan       list JTAG cables/devices and find the AS02MC04"
	@echo "make device-info   read IDCODE, DNA, config status, SYSMON (non-destructive)"
	@echo "make lint          Tcl syntax check + Verilator lint of all SystemVerilog"
	@echo "Variables: JTAG_SERIAL=$(or $(JTAG_SERIAL),<auto>) JTAG_FREQ=$(JTAG_FREQ) VIVADO_SETTINGS=$(VIVADO_SETTINGS)"

hw-scan:
	@$(VIVADO_BATCH) scripts/hw_scan.tcl 2>&1 | grep -E '^(SCAN|BSP)'; exit $${PIPESTATUS[0]}

device-info:
	@$(VIVADO_BATCH) tests/device_info.tcl 2>&1 | grep -E '^(INFO: [^[]|PASS|FAIL|BSP)'; exit $${PIPESTATUS[0]}

lint: lint-tcl lint-sv

lint-tcl:
	@python3 scripts/check_tcl.py $$(git ls-files '*.tcl')

lint-sv:
ifneq ($(strip $(SV_SOURCES)),)
	verilator --lint-only -Wall $(SV_SOURCES)
else
	@echo "lint-sv: no SystemVerilog sources yet"
endif
