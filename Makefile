# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Top-level entry points. Hardware targets talk to the board over JTAG via Vivado hw_server.

SHELL := /bin/bash

VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
JTAG_SERIAL     ?=
JTAG_FREQ       ?= 6000000
# Flash readback was more reliable at 15 MHz than at 6 MHz on our bench (docs/troubleshooting.md).
FLASH_JTAG_FREQ ?= 15000000
PYTHON          ?= .venv/bin/python
export JTAG_SERIAL JTAG_FREQ

VIVADO_BATCH = bash -c 'source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace -source "$$0"'

VERILATOR_LINT = verilator --lint-only --quiet -Wall lib/lint/verilator.vlt lib/lint/xilinx_stubs.sv -y lib/rtl -y examples/eth_sfp/rtl
LIB_SV   := $(wildcard lib/rtl/*.sv)
DG_SV    := $(wildcard tests/design_guide/rtl/*.sv)
EXAMPLES := $(patsubst examples/%/Makefile,%,$(wildcard examples/*/Makefile))
TCL      := $(shell find scripts tests examples board -name '*.tcl' -not -path '*/build/*' -not -path '*/.Xil/*' 2>/dev/null)

VIVADO_ARGS = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace

.PHONY: help hw-scan device-info lint lint-tcl lint-gen lint-links lint-spdx lint-sv sim test-sw flash-backup flash-boot new-project

help:
	@echo "make hw-scan       list JTAG cables/devices and find the AS02MC04"
	@echo "make device-info   read IDCODE, DNA, config status, SYSMON (non-destructive)"
	@echo "make flash-backup FLASH_BACKUP=<file.bin>   read the whole QSPI flash (flash is not modified)"
	@echo "make flash-boot    reconfigure the FPGA from flash and report boot status"
	@echo "make new-project NAME=<name> DIR=<dir> [FLOW=rtl|bd]   Vivado GUI project for the board"
	@echo "make lint          Tcl syntax, generated files, Markdown links, SPDX headers, Verilator lint"
	@echo "make sim           cocotb testbenches (needs .venv, see docs/dependencies.md)"
	@echo "make test-sw       build the host software (sw/), test it against the mock card (also under ASan/UBSan)"
	@echo "Variables: JTAG_SERIAL=$(or $(JTAG_SERIAL),<auto>) JTAG_FREQ=$(JTAG_FREQ) VIVADO_SETTINGS=$(VIVADO_SETTINGS)"

hw-scan:
	@$(VIVADO_BATCH) scripts/hw_scan.tcl 2>&1 | grep -E '^(SCAN|BSP)'; exit $${PIPESTATUS[0]}

device-info:
	@$(MAKE) -s -C tests device-info

flash-backup:
	@test -n "$(FLASH_BACKUP)" || { echo "usage: make flash-backup FLASH_BACKUP=<file.bin>"; exit 2; }
	@JTAG_FREQ=$(FLASH_JTAG_FREQ) $(VIVADO_ARGS) -source scripts/flash.tcl -tclargs backup $(abspath $(FLASH_BACKUP)) 2>&1 | grep -E '^(BSP|PASS|FAIL|ERROR)'; exit $${PIPESTATUS[0]}

flash-boot:
	@$(VIVADO_ARGS) -source scripts/flash.tcl -tclargs boot 2>&1 | grep -E '^(INFO: [^[]|BSP|PASS|FAIL|ERROR)'; exit $${PIPESTATUS[0]}

FLOW ?= rtl
new-project:
	@test -n "$(NAME)" -a -n "$(DIR)" || { echo "usage: make new-project NAME=<name> DIR=<dir> [FLOW=rtl|bd]"; exit 2; }
	@$(VIVADO_ARGS) -source scripts/new_project.tcl -tclargs $(NAME) $(abspath $(DIR)) $(FLOW) 2>&1 | grep -E '^(AS02MC04|ERROR)'; exit $${PIPESTATUS[0]}

lint:lint-tcl lint-gen lint-links lint-spdx lint-sv

lint-links:
	@python3 scripts/check_links.py

lint-spdx:
	@python3 scripts/check_spdx.py

lint-tcl:
	@python3 scripts/check_tcl.py $(TCL)

lint-gen:
	@python3 scripts/gen_board_files.py --check && echo "lint-gen: board files up to date"

# Library modules are linted standalone; each example is linted from its top level.
lint-sv:
	@set -e; for f in $(LIB_SV) $(DG_SV); do $(VERILATOR_LINT) $$f --top-module $$(basename $$f .sv); done
	@set -e; for ex in $(EXAMPLES); do \
	    top=$$(sed -n 's/^TOP *:= *//p' examples/$$ex/Makefile); \
	    $(VERILATOR_LINT) $(LIB_SV) examples/$$ex/rtl/*.sv --top-module $$top; done
	@echo "lint-sv: $(words $(LIB_SV)) library module(s), $(words $(EXAMPLES)) example(s), $(words $(DG_SV)) design-guide experiment(s) clean"

sim:
	$(PYTHON) -m pytest -q tests/py lib/tb $(wildcard examples/*/tb)

test-sw:
	@$(MAKE) -s -C sw/as02dma test
	@$(MAKE) -s -C sw/as02dma test-san
	@$(if $(DISPLAY),,$(if $(shell command -v xvfb-run),xvfb-run -a)) $(PYTHON) -m pytest -q sw/tests
