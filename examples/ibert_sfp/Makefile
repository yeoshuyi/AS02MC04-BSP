# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
#   make           build both IBERT bitstreams: build/10.3125/ and build/25.0/
#   make clean
# Run the BER test with `make -C ../../tests ibert`.

SHELL := /bin/bash
TOP   := as02mc04_ibert_sfp
ROOT  := $(abspath ../..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
RATES := 10.3125 25.0
DEPS  := $(wildcard rtl/*.sv ip/*.tcl *.xdc) build.tcl $(ROOT)/scripts/tcl/as02mc04_build.tcl $(wildcard $(ROOT)/board/xdc/*.xdc)

# A bitstream that failed timing is written before the check; never leave it to look up to date.
.DELETE_ON_ERROR:

.PHONY: all clean
all: $(foreach r,$(RATES),build/$(r)/$(TOP).bit)

build/%/$(TOP).bit: $(DEPS)
	@mkdir -p build/$*
	@$(VIVADO) -source build.tcl -tclargs $* > build/$*/vivado.log 2>&1 || true
	@grep -E '^BSP-BUILD|^(CRITICAL WARNING|ERROR):' build/$*/vivado.log | sort | uniq -c | sort -rn | head -20
	@grep -q '^BSP-BUILD:' build/$*/vivado.log && ! grep -q '^BSP-BUILD-ERROR' build/$*/vivado.log

clean:
	@python3 -c "import shutil; shutil.rmtree('build', ignore_errors=True); shutil.rmtree('.Xil', ignore_errors=True)"
