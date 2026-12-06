# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# List every JTAG target and device visible to hw_server, and mark which one is the AS02MC04.
# Read-only: nothing is programmed. Usage: vivado -mode batch -source scripts/hw_scan.tcl

source [file join [file dirname [info script]] tcl as02mc04_hw.tcl]

open_hw_manager
connect_hw_server -url [bsp::env_or HW_SERVER localhost:3121] -allow_non_jtag
set found 0
foreach t [get_hw_targets -quiet] {
    set_property PARAM.FREQUENCY [bsp::env_or JTAG_FREQ 6000000] $t
    if {[catch {open_hw_target $t} err]} {
        puts "SCAN: $t  (cannot open: [lindex [split $err \n] 0])"
        continue
    }
    foreach d [get_hw_devices -quiet] {
        set id [get_property IDCODE_HEX $d]
        set tag ""
        if {[string equal -nocase $id $bsp::expected_idcode]} {
            set tag "  <== AS02MC04 (XCKU3P)"
            incr found
        }
        puts "SCAN: $t  [get_property PART $d]  IDCODE=0x$id$tag"
    }
    close_hw_target
}
bsp::close_board
if {$found == 0} { bsp::die "no XCKU3P found on any cable" }
puts "SCAN: $found AS02MC04 board(s) found"
