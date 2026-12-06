# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Common rules for examples/<name>/Makefile. The including Makefile sets TOP.
#   make            build the bitstream (Vivado batch, non-project)
#   make program    load it over JTAG (volatile; flash untouched)
#   make sim        run the cocotb testbenches in tb/
#   make clean      delete this example's build/ directory

SHELL := /bin/bash
ROOT  := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
PYTHON ?= $(ROOT)/.venv/bin/python
BIT := build/$(TOP).bit
DEPS := $(shell find rtl ip -type f 2>/dev/null) $(wildcard *.xdc) build.tcl \
        $(wildcard $(ROOT)/lib/rtl/*.sv) $(wildcard $(ROOT)/board/xdc/*.xdc) $(ROOT)/scripts/tcl/as02mc04_build.tcl

.PHONY: all program sim clean

all: $(BIT)

$(BIT): $(DEPS)
	@mkdir -p build
	@$(VIVADO) -source build.tcl > build/vivado.log 2>&1 || true
	@grep -E '^BSP-BUILD|^(CRITICAL WARNING|ERROR):' build/vivado.log | sort | uniq -c | sort -rn | head -40
	@grep -q '^BSP-BUILD:' build/vivado.log && ! grep -q '^BSP-BUILD-ERROR' build/vivado.log

program: $(BIT)
	@$(VIVADO) -source $(ROOT)/scripts/program.tcl -tclargs $(abspath $(BIT)) 2>&1 | grep -E '^(BSP|PASS|FAIL)'; exit $${PIPESTATUS[0]}

sim:
	@$(PYTHON) -m pytest -q tb

clean:
	@python3 -c "import shutil; shutil.rmtree('build', ignore_errors=True); shutil.rmtree('.Xil', ignore_errors=True)"
