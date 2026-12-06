# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware tests. All are non-destructive: JTAG volatile configuration only.
#   make device-info   identity, config status, SYSMON rails (no programming)
#   make clocks        program blinky; check 100 / 156.25 / 100 MHz clocks and bank VCCO
#   make ibert         GTY bit-error-ratio test of both SFP lanes, internal loopback (~5 min)
#   make jtag_axi      JTAG-to-AXI4 bridge: single, burst, 4 KiB-crossing and 64 KiB memory tests
#   make eth10g        10GBASE-R MAC/PCS on both SFP lanes in near-end PMA loopback (~1 min)
#   make eth25g        the same at 25GBASE-R

SHELL := /bin/bash
ROOT  := $(abspath ..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
FILTER = grep -E '^(INFO: [^[]|PASS|FAIL|BSP)'

.PHONY: device-info clocks ibert jtag_axi eth10g eth25g

device-info:
	@$(VIVADO) -source device_info.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

clocks:
	@$(MAKE) -s -C $(ROOT)/examples/blinky
	@$(VIVADO) -source clocks.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

ibert:
	@$(MAKE) -s -C $(ROOT)/examples/ibert_sfp
	@$(VIVADO) -source ibert.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

jtag_axi:
	@$(MAKE) -s -C $(ROOT)/examples/jtag_axi_bridge
	@$(VIVADO) -source jtag_axi.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

eth10g eth25g: eth%:
	@$(MAKE) -s -C $(ROOT)/examples/eth_sfp build/$*/as02mc04_eth_sfp.bit
	@$(VIVADO) -source eth_sfp.tcl -tclargs $* 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}
