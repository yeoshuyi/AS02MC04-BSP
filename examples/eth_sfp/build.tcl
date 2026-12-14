# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl -tclargs <10g|25g>   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
set ::eth_rate [expr {[llength $argv] ? [lindex $argv 0] : "10g"}]
if {$::eth_rate ni {10g 25g}} { error "rate must be 10g or 25g" }
set data_w [expr {$::eth_rate eq "25g" ? 128 : 64}]

set lib [file join $bsp::root lib rtl]
set lib_modules {
    bsp_sync_bit bsp_cdc_gray_count
    bsp_crc32_word bsp_eth_mac_tx bsp_eth_mac_rx
    bsp_baser_encoder bsp_baser_decoder bsp_baser_scrambler bsp_baser_descrambler
    bsp_baser_tx_gearbox bsp_baser_rx_gearbox bsp_baser_block_lock
    bsp_eth_pcs bsp_eth_mac_pcs bsp_eth_pkt_gen bsp_eth_pkt_check
}
set sources {}
foreach m $lib_modules { lappend sources [file join $lib $m.sv] }
lappend sources [file join $here rtl eth_sfp_regs.sv] [file join $here rtl eth_sfp_ports.sv] \
    [file join $here rtl as02mc04_eth_sfp.sv]
bsp::build -top as02mc04_eth_sfp \
    -generics [list DATA_W=$data_w] \
    -sources $sources \
    -xdc {clk_sys clk_sfp_ref sfp_gt sfp_ctrl} \
    -extra_xdc [list [file join $here eth_sfp.xdc]] \
    -ips [list [file join $here ip jtag_axi_0.tcl] [file join $here ip gt_sfp.tcl]] \
    -out [file join $here build $::eth_rate]
