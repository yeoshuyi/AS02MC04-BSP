# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
bsp::build -top as02mc04_jtag_axi_bridge \
    -sources [list [file join $bsp::root lib rtl bsp_axi4_ram.sv] [file join $here rtl as02mc04_jtag_axi_bridge.sv]] \
    -xdc {clk_sys} \
    -extra_xdc [list [file join $here jtag_axi_bridge.xdc]] \
    -ips [list [file join $here ip jtag_axi_full.tcl]] \
    -out [file join $here build]
