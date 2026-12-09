# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Common rules for examples/<name>/Makefile. The including Makefile sets TOP.
#   make            build the bitstream (Vivado batch, non-project)
#   make program    load it over JTAG (volatile; flash untouched)
#   make sim        run the cocotb testbenches in tb/
#   make clean      delete this example's build/ directory
#   make flash-image                    package the bitstream as build/$(TOP).mcs
#   make flash FLASH_BACKUP=<file.bin>  write it to the QSPI flash (see docs/flashing.md)

SHELL := /bin/bash
ROOT  := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
PYTHON ?= $(ROOT)/.venv/bin/python
FLASH_JTAG_FREQ ?= 15000000
BIT := build/$(TOP).bit
DEPS := $(shell find rtl ip -type f 2>/dev/null) $(wildcard *.xdc) build.tcl \
        $(wildcard $(ROOT)/lib/rtl/*.sv) $(wildcard $(ROOT)/board/xdc/*.xdc) $(ROOT)/scripts/tcl/as02mc04_build.tcl

MCS := build/$(TOP).mcs

# A bitstream that failed timing is written before the check; never leave it to look up to date.
.DELETE_ON_ERROR:

.PHONY: all program sim clean flash-image flash

all: $(BIT)

# Flash image and flash programming (docs/flashing.md). `flash` refuses to run without a full backup.
flash-image: $(MCS)

$(MCS): $(BIT)
	@$(VIVADO) -source $(ROOT)/scripts/make_flash_image.tcl -tclargs $(abspath $(BIT)) $(abspath $(MCS)) 2>&1 | grep -E '^(BSP|ERROR)'; exit $${PIPESTATUS[0]}

flash: $(MCS)
	@test -n "$(FLASH_BACKUP)" || { echo "set FLASH_BACKUP=<full 32 MiB flash backup .bin>; see docs/flashing.md"; exit 2; }
	@JTAG_FREQ=$(FLASH_JTAG_FREQ) $(VIVADO) -source $(ROOT)/scripts/flash.tcl -tclargs program $(abspath $(MCS)) $(abspath $(FLASH_BACKUP)) 2>&1 | grep -E '^(BSP|PASS|FAIL|ERROR)'; exit $${PIPESTATUS[0]}

$(BIT): $(DEPS)
	@mkdir -p build
	@$(VIVADO) -source build.tcl > build/vivado.log 2>&1 || true
	@grep -E '^BSP-BUILD|^(CRITICAL WARNING|ERROR):' build/vivado.log | sort | uniq -c | sort -rn | head -40
	@grep -q '^BSP-BUILD:' build/vivado.log && ! grep -q '^BSP-BUILD-ERROR' build/vivado.log

program: $(BIT)
	@$(VIVADO) -source $(ROOT)/scripts/program.tcl -tclargs $(abspath $(BIT)) 2>&1 | grep -E '^(BSP|PASS|FAIL)'; exit $${PIPESTATUS[0]}

sim:
	@$(if $(wildcard tb),$(PYTHON) -m pytest -q tb,echo "$(TOP): no testbenches in tb/")

clean:
	@python3 -c "import shutil; shutil.rmtree('build', ignore_errors=True); shutil.rmtree('.Xil', ignore_errors=True)"
