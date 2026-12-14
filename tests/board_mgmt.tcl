# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware tests of examples/board_mgmt (all read-only towards the board's devices):
#   vivado -mode batch -source board_mgmt.tcl -tclargs <eeprom|mem|sysmon>
#   eeprom  scan the local I2C bus and the PCIe-edge SMBus (current-address reads only), then read
#           every EEPROM found twice and require identical data; SFP buses must answer only if a
#           module is present
#   mem     write and read back the whole 512 KiB UltraRAM over the AXI4 master, two patterns
#   sysmon  read temperature and supplies over AXI4-Lite -> DRP and compare them with the values
#           Vivado reads over JTAG
# Exit 0 = PASS, 1 = FAIL, 2 = setup.

set here [file dirname [file normalize [info script]]]
source [file join $here .. scripts tcl as02mc04_hw.tcl]
source [file join $here .. scripts tcl as02mc04_axi.tcl]

set mode [expr {[llength $argv] ? [lindex $argv 0] : "eeprom"}]
if {$mode ni {eeprom mem sysmon}} { bsp::die "mode must be eeprom, mem or sysmon" }
set bit [file join $here .. examples board_mgmt build as02mc04_board_mgmt.bit]
if {![file exists $bit]} { bsp::die "build the example first: make -C examples/board_mgmt" }

# Register map: examples/board_mgmt/rtl/as02mc04_board_mgmt.sv and the modules' file headers.
set REGS 0x0000; set I2C 0x1000; set DRP 0x2000
set BUS_NAMES {0 "local I2C" 1 "SMBus" 2 "SFP0" 3 "SFP1"}

set failures {}
proc check {name ok detail} {
    upvar #0 failures failures
    puts [format "INFO: %-44s %s  %s" $name [expr {$ok ? "ok" : "FAIL"}] $detail]
    if {!$ok} { lappend failures $name }
}
proc rd {addr} { return [lindex [bsp::axi::read $addr] 0] }
proc wr {addr value} { bsp::axi::write $addr [list $value] }

# One I2C read transaction; returns {status bytes}. status bit 2 = no acknowledge, bit 3 = clock-stretch
# timeout; either means the transaction was abandoned and there is no data.
proc i2c_read {bus device address length addr_bytes} {
    wr [expr {$::I2C + 0x08}] $device
    wr [expr {$::I2C + 0x0C}] $address
    wr [expr {$::I2C + 0x10}] $length
    wr [expr {$::I2C + 0x00}] [expr {1 | ($addr_bytes << 4) | ($bus << 8)}]
    for {set i 0} {$i < 200} {incr i} {
        set status [rd [expr {$::I2C + 0x04}]]
        if {!($status & 1)} break
        after 5
    }
    set bytes {}
    if {!($status & 0xC)} {
        foreach w [bsp::axi::read [expr {$::I2C + 0x400}] [expr {($length + 3) / 4}]] {
            for {set b 0} {$b < 4} {incr b} { lappend bytes [expr {($w >> (8 * $b)) & 0xFF}] }
        }
    }
    return [list $status [lrange $bytes 0 [expr {$length - 1}]]]
}

# EEPROM contents can include board serial numbers, so logs show only a checksum.
proc checksum {bytes} {
    set sum 0
    foreach b $bytes { set sum [expr {($sum + $b) & 0xFFFF}] }
    return $sum
}

proc printable {bytes} {
    set s ""
    foreach b $bytes { append s [expr {$b >= 0x20 && $b < 0x7F ? [format %c $b] : "."}] }
    return $s
}

set dev [bsp::open_board]
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
set_property FULL_PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device $dev

switch $mode {
    eeprom {
        bsp::axi::use lite
        check "register block identity" [expr {[rd $REGS] == 0x41533032 && [rd [expr {$REGS + 8}]] == 0x4D474D54}] ""
        set sideband [rd [expr {$REGS + 0x14}]]
        foreach bus {0 1} {
            set found {}
            for {set a 0x08} {$a < 0x78} {incr a} {
                lassign [i2c_read $bus $a 0 1 0] status
                if {!($status & 0xC)} { lappend found [format 0x%02x $a] }
            }
            check "[dict get $BUS_NAMES $bus] scan" [expr {[llength $found] > 0}] "devices: $found"
            foreach a $found {
                # 24Cxx EEPROMs answer at 0x50..0x57. Their address size is not known up front, and a
                # 2-byte pointer write to a 1-byte-address part would store the second byte as data.
                # So first set a 1-byte pointer (never a data write on any 24Cxx). Two reads from it
                # differ only if the part ignored it, which proves 2-byte addressing.
                if {$a < 0x50 || $a > 0x57} continue
                set pointer 1
                lassign [i2c_read $bus $a 0 256 1] s1 d1
                lassign [i2c_read $bus $a 0 256 1] s2 d2
                if {$d1 ne $d2} {
                    set pointer 2
                    lassign [i2c_read $bus $a 0 256 2] s1 d1
                    lassign [i2c_read $bus $a 0 256 2] s2 d2
                }
                check "[dict get $BUS_NAMES $bus] EEPROM $a read twice" [expr {$s1 == 2 && $s2 == 2 && $d1 eq $d2}] \
                    [format "%d-byte pointer, 256 bytes, sum 0x%04x" $pointer [checksum $d1]]
            }
        }
        foreach port {0 1} {
            set present [expr {!(($sideband >> $port) & 1)}]
            lassign [i2c_read [expr {2 + $port}] 0x50 0 128 1] status data
            set answered [expr {!($status & 0xC)}]
            set detail [expr {$present ? "module present, vendor \"[printable [lrange $data 20 35]]\"" : "cage empty"}]
            check "SFP$port module EEPROM answers only if present" [expr {$answered == $present}] $detail
        }
    }
    mem {
        bsp::axi::use full
        set bytes [expr {512 * 1024}]
        foreach seed {1 2} {
            set t0 [clock milliseconds]
            set errors [bsp::axi::memtest 0 $bytes $seed]
            set secs [expr {([clock milliseconds] - $t0) / 1000.0}]
            check "UltraRAM 512 KiB write/read, pattern $seed" [expr {$errors == 0}] \
                [format "errors=%d (%.1f s, %.0f KiB/s both ways)" $errors $secs [expr {2 * $bytes / 1024.0 / $secs}]]
        }
    }
    sysmon {
        bsp::axi::use lite
        set sm [lindex [get_hw_sysmons -of_objects $dev] 0]
        refresh_hw_sysmon $sm
        # SYSMONE4 status registers and transfer functions (UG580): temperature with the on-chip
        # reference, supplies on a 3 V scale, VUSER of HD banks on a 6 V scale.
        set code [expr {[rd [expr {$DRP + 4 * 0x00}]] & 0xFFFF}]
        set t_axi [expr {$code * 509.3140064 / 65536.0 - 280.23087870}]
        set t_jtag [get_property TEMPERATURE $sm]
        check "temperature, AXI vs JTAG" [expr {abs($t_axi - $t_jtag) < 3.0 && $t_axi < 85.0}] \
            [format "%.1f C vs %.1f C" $t_axi $t_jtag]
        foreach {name reg lo hi} {VCCINT 0x01 0.825 0.876 VCCAUX 0x02 1.746 1.854 VCCBRAM 0x06 0.825 0.876} {
            set v [expr {([rd [expr {$DRP + 4 * $reg}]] & 0xFFFF) * 3.0 / 65536.0}]
            set vj [get_property $name $sm]
            check "$name, AXI vs JTAG" [expr {$v >= $lo && $v <= $hi && abs($v - $vj) < 0.01}] \
                [format "%.3f V vs %.3f V" $v $vj]
        }
        foreach {name reg} {"VCCO bank 86" 0x80 "VCCO bank 87" 0x81} {
            set v [expr {([rd [expr {$DRP + 4 * $reg}]] & 0xFFFF) * 6.0 / 65536.0}]
            check $name [expr {$v > 3.1 && $v < 3.5}] [format "%.3f V (3.3 V expected)" $v]
        }
    }
}

bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: board_mgmt $mode"
