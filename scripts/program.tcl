# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Load a bitstream into the AS02MC04 over JTAG (volatile configuration; flash is not touched).
# Usage: vivado -mode batch -source scripts/program.tcl -tclargs <file.bit> [<file.ltx>]

source [file join [file dirname [info script]] tcl as02mc04_hw.tcl]

set bit [lindex $argv 0]
if {$bit eq "" || ![file exists $bit]} { bsp::die "bitstream not found: '$bit'" }
set ltx [lindex $argv 1]
if {$ltx eq ""} { set ltx [file rootname $bit].ltx }

set dev [bsp::open_board]
set_property PROGRAM.FILE $bit $dev
if {[file exists $ltx]} {
    set_property PROBES.FILE $ltx $dev
    set_property FULL_PROBES.FILE $ltx $dev
} else {
    set_property PROBES.FILE {} $dev
    set_property FULL_PROBES.FILE {} $dev
}
program_hw_devices $dev
bsp::refresh_device $dev
set done [get_property {REGISTER.CONFIG_STATUS.BIT[14]_DONE_PIN} $dev]
bsp::log "programmed [file tail $bit], DONE=$done, USR_ACCESS=[get_property REGISTER.USR_ACCESS $dev]"
bsp::close_board
if {$done ne "1"} { puts "FAIL: DONE not high"; exit 1 }
puts "PASS: program"
