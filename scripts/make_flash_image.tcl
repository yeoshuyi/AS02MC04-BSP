# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Package a bitstream as a QSPI flash image for the AS02MC04 (MT25QU256, SPIx4, offset 0).
# Usage: vivado -mode batch -source scripts/make_flash_image.tcl -tclargs <in.bit> <out.mcs>
set bit [lindex $argv 0]
set mcs [lindex $argv 1]
if {![file exists $bit] || $mcs eq ""} {
    puts "BSP-ERROR: usage: make_flash_image.tcl <in.bit> <out.mcs>"
    exit 2
}
write_cfgmem -force -format mcs -size 32 -interface SPIx4 -loadbit "up 0x00000000 $bit" -file $mcs
puts "BSP: wrote $mcs"
