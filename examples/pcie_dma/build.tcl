# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl   (or `make` in this directory)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
set lib [file join $bsp::root lib rtl]
set sources {}
foreach m {bsp_axi4_ram bsp_axil_demux bsp_axil_drp} { lappend sources [file join $lib $m.sv] }
lappend sources [file join $here rtl pcie_dma_regs.sv] [file join $here rtl as02mc04_pcie_dma.sv]
bsp::build -top as02mc04_pcie_dma \
    -sources $sources \
    -xdc {clk_sys clk_pcie_ref pcie_perst pcie_gt} \
    -extra_xdc [list [file join $here pcie_dma.xdc]] \
    -ips [list [file join $here ip xdma_0.tcl]] \
    -out [file join $here build]
