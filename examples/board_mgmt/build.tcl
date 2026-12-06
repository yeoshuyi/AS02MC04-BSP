# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
set lib [file join $bsp::root lib rtl]
set sources {}
foreach m {bsp_sync_bit bsp_axi4_ram bsp_axil_demux bsp_i2c_master bsp_axil_i2c_reader bsp_axil_drp} {
    lappend sources [file join $lib $m.sv]
}
lappend sources [file join $here rtl board_mgmt_regs.sv] [file join $here rtl as02mc04_board_mgmt.sv]
bsp::build -top as02mc04_board_mgmt \
    -sources $sources \
    -xdc {clk_sys led i2c smbus sfp_i2c sfp_ctrl} \
    -ips [list [file join $here ip jtag_axi_full.tcl] [file join $here ip jtag_axi_lite.tcl]] \
    -out [file join $here build]
