# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Top-level entry points. Hardware targets talk to the board over JTAG via Vivado hw_server.

SHELL := /bin/bash

VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
JTAG_SERIAL     ?=
JTAG_FREQ       ?= 6000000
PYTHON          ?= .venv/bin/python
export JTAG_SERIAL JTAG_FREQ

VIVADO_BATCH = bash -c 'source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace -source "$$0"'

VERILATOR_LINT = verilator --lint-only --quiet -Wall lib/lint/verilator.vlt lib/lint/xilinx_stubs.sv
LIB_SV   := $(wildcard lib/rtl/*.sv)
EXAMPLES := $(patsubst examples/%/Makefile,%,$(wildcard examples/*/Makefile))
TCL      := $(shell find scripts tests examples board -name '*.tcl' -not -path '*/build/*' 2>/dev/null)

.PHONY: help hw-scan device-info lint lint-tcl lint-gen lint-sv sim

help:
	@echo "make hw-scan       list JTAG cables/devices and find the AS02MC04"
	@echo "make device-info   read IDCODE, DNA, config status, SYSMON (non-destructive)"
	@echo "make lint          Tcl syntax, generated board files up to date, Verilator lint"
	@echo "make sim           cocotb testbenches (needs .venv, see docs/dependencies.md)"
	@echo "Variables: JTAG_SERIAL=$(or $(JTAG_SERIAL),<auto>) JTAG_FREQ=$(JTAG_FREQ) VIVADO_SETTINGS=$(VIVADO_SETTINGS)"

hw-scan:
	@$(VIVADO_BATCH) scripts/hw_scan.tcl 2>&1 | grep -E '^(SCAN|BSP)'; exit $${PIPESTATUS[0]}

device-info:
	@$(MAKE) -s -C tests device-info

lint: lint-tcl lint-gen lint-sv

lint-tcl:
	@python3 scripts/check_tcl.py $(TCL)

lint-gen:
	@python3 scripts/gen_board_files.py --check && echo "lint-gen: board files up to date"

# Library modules are linted standalone; each example is linted from its top level.
lint-sv:
	@set -e; for f in $(LIB_SV); do $(VERILATOR_LINT) $$f --top-module $$(basename $$f .sv); done
	@set -e; for ex in $(EXAMPLES); do \
	    top=$$(sed -n 's/^TOP := //p' examples/$$ex/Makefile); \
	    $(VERILATOR_LINT) $(LIB_SV) examples/$$ex/rtl/*.sv --top-module $$top; done
	@echo "lint-sv: $(words $(LIB_SV)) library module(s), $(words $(EXAMPLES)) example(s) clean"

sim:
	$(PYTHON) -m pytest -q lib/tb $(wildcard examples/*/tb)
