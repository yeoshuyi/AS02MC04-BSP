# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
set lib [file join $bsp::root lib rtl]
set sources {}
foreach m {
    bsp_axi4_ram bsp_axil_demux bsp_axil_drp bsp_sync_bit bsp_cdc_gray_count
    bsp_crc32_word bsp_eth_mac_tx bsp_eth_mac_rx
    bsp_baser_encoder bsp_baser_decoder bsp_baser_scrambler bsp_baser_descrambler
    bsp_baser_tx_gearbox bsp_baser_rx_gearbox bsp_baser_block_lock
    bsp_eth_pcs bsp_eth_mac_pcs bsp_eth_pkt_gen bsp_eth_pkt_check
} { lappend sources [file join $lib $m.sv] }
# The Ethernet ports and their 10G transceiver IP come from the eth_sfp example.
set eth [file join $bsp::root examples eth_sfp]
set ::eth_rate 10g
lappend sources [file join $eth rtl eth_sfp_regs.sv] [file join $eth rtl eth_sfp_ports.sv]
lappend sources [file join $here rtl pcie_dma_regs.sv] [file join $here rtl as02mc04_pcie_dma.sv]
bsp::build -top as02mc04_pcie_dma \
    -sources $sources \
    -xdc {clk_sys clk_pcie_ref pcie_perst pcie_gt clk_sfp_ref sfp_gt sfp_ctrl} \
    -extra_xdc [list [file join $here pcie_dma.xdc]] \
    -ips [list [file join $here ip xdma_0.tcl] [file join $eth ip gt_sfp.tcl]] \
    -out [file join $here build]
