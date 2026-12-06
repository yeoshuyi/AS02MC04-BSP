# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Checks that Vivado loads the generated board files (board/board_files) and sees every interface.
# No hardware needed: vivado -mode batch -source board_files.tcl. Exit 0 = PASS, 1 = FAIL.
set here [file dirname [file normalize [info script]]]
set_param board.repoPaths [list [file join $here .. board board_files]]
set parts [get_board_parts -quiet *as02mc04*]
puts "INFO: board parts: $parts"
if {[llength $parts] != 1} { puts "FAIL: expected one AS02MC04 board part"; exit 1 }
create_project -in_memory -part xcku3p-ffvb676-1-e
set_property board_part [lindex $parts 0] [current_project]
set expected {iic_fru iic_sfp0 iic_sfp1 iic_smbus led_4bits led_status_5bits reset sfp_status_6bits sys_diff_clock}
set found [lsort [get_board_part_interfaces]]
puts "INFO: interfaces: $found"
if {$found ne [lsort $expected]} { puts "FAIL: interface list differs from $expected"; exit 1 }
puts "PASS: board_files"
