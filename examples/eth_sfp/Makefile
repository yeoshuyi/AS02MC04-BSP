# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
#   make           build both bitstreams: build/10g/ and build/25g/
#   make sim       run the cocotb testbenches in tb/
#   make clean
# Hardware tests: `make -C ../../tests eth10g` and `make -C ../../tests eth25g`.

SHELL := /bin/bash
TOP   := as02mc04_eth_sfp
ROOT  := $(abspath ../..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
PYTHON ?= $(ROOT)/.venv/bin/python
RATES := 10g 25g
DEPS  := $(wildcard rtl/*.sv ip/*.tcl *.xdc) build.tcl $(wildcard $(ROOT)/lib/rtl/*.sv) \
         $(ROOT)/scripts/tcl/as02mc04_build.tcl $(wildcard $(ROOT)/board/xdc/*.xdc)

# A bitstream that failed timing is written before the check; never leave it to look up to date.
.DELETE_ON_ERROR:

.PHONY: all sim clean
all: $(foreach r,$(RATES),build/$(r)/$(TOP).bit)

build/%/$(TOP).bit: $(DEPS)
	@mkdir -p build/$*
	@$(VIVADO) -source build.tcl -tclargs $* > build/$*/vivado.log 2>&1 || true
	@grep -E '^BSP-BUILD|^(CRITICAL WARNING|ERROR):' build/$*/vivado.log | sort | uniq -c | sort -rn | head -20
	@grep -q '^BSP-BUILD:' build/$*/vivado.log && ! grep -q '^BSP-BUILD-ERROR' build/$*/vivado.log

sim:
	@$(PYTHON) -m pytest -q tb

clean:
	@python3 -c "import shutil; shutil.rmtree('build', ignore_errors=True); shutil.rmtree('.Xil', ignore_errors=True)"
