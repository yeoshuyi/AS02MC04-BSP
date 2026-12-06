# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Build: vivado -mode batch -source build.tcl -tclargs <line rate Gb/s>   (or `make`, which builds both)
set here [file dirname [file normalize [info script]]]
source [file join $here .. .. scripts tcl as02mc04_build.tcl]
set ::ibert_line_rate [lindex $argv 0]
if {$::ibert_line_rate eq ""} { set ::ibert_line_rate 10.3125 }
bsp::build -top as02mc04_ibert_sfp \
    -sources [list [file join $here rtl as02mc04_ibert_sfp.sv]] \
    -xdc {clk_sys clk_sfp_ref} \
    -extra_xdc [list [file join $here ibert_sfp.xdc]] \
    -ips [list [file join $here ip ibert_0.tcl]] \
    -out [file join $here build $::ibert_line_rate]
