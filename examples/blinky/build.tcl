# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
bsp::build -top as02mc04_blinky \
    -sources [list \
        [file join $bsp::root lib rtl bsp_sync_bit.sv] \
        [file join $bsp::root lib rtl bsp_freq_counter.sv] \
        [file join $here rtl blinky_regs.sv] \
        [file join $here rtl as02mc04_blinky.sv]] \
    -xdc {clk_sys clk_sfp_ref clk_pcie_ref led button pcie_perst sfp_ctrl} \
    -extra_xdc [list [file join $here blinky.xdc]] \
    -ips [list [file join $here ip jtag_axi_0.tcl]] \
    -out [file join $here build]
