# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware tests. All are non-destructive: JTAG volatile configuration only.
#   make device-info   identity, config status, SYSMON rails (no programming)
#   make clocks        program blinky; check 100 / 156.25 / 100 MHz clocks and bank VCCO

SHELL := /bin/bash
ROOT  := $(abspath ..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
FILTER = grep -E '^(INFO: [^[]|PASS|FAIL|BSP)'

.PHONY: device-info clocks

device-info:
	@$(VIVADO) -source device_info.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

clocks:
	@$(MAKE) -s -C $(ROOT)/examples/blinky
	@$(VIVADO) -source clocks.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}
