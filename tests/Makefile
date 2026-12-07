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
#   make eeprom        read-only I2C: bus scans, FRU EEPROMs read twice, SFP module presence
#   make mem           512 KiB UltraRAM write/read-back over JTAG-to-AXI4
#   make sysmon        temperature and supplies over AXI4-Lite -> DRP, compared with JTAG readings
#   make board_files   Vivado loads board/board_files (no hardware needed)
#   make new_project   scripts/new_project.tcl: RTL and block-design projects build with timing met (no hardware)
#   make design_guide  out-of-context experiments behind docs/design_guide.md (~20 min, no hardware)

SHELL := /bin/bash
ROOT  := $(abspath ..)
VIVADO_SETTINGS ?= /tools/Xilinx/2025.1/Vivado/settings64.sh
VIVADO = source $(VIVADO_SETTINGS) >/dev/null && vivado -mode batch -nojournal -nolog -notrace
FILTER = grep -E '^(INFO: [^[]|PASS|FAIL|BSP)'

.PHONY: device-info clocks ibert jtag_axi eth10g eth25g eeprom mem sysmon board_files new_project design_guide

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

board_files:
	@$(VIVADO) -source board_files.tcl 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

design_guide:
	@mkdir -p build/design_guide
	@cd build/design_guide && $(VIVADO) -source $(CURDIR)/design_guide/run.tcl 2>&1 | grep -E '^(RESULT|PASS|FAIL|ERROR)'; exit $${PIPESTATUS[0]}

new_project:
	@rm -rf build/new_project && mkdir -p build/new_project
	@cd build/new_project && $(VIVADO) -source $(CURDIR)/new_project.tcl -tclargs $(CURDIR)/build/new_project 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}

eeprom mem sysmon:
	@$(MAKE) -s -C $(ROOT)/examples/board_mgmt
	@$(VIVADO) -source board_mgmt.tcl -tclargs $@ 2>&1 | $(FILTER); exit $${PIPESTATUS[0]}
