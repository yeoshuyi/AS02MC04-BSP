# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Non-destructive identity and health check for the AS02MC04 over JTAG.
# Reports: IDCODE, Device DNA, configuration/boot status, eFUSE user/security,
# SYSMON temperature and rails. Checks the rails against the XCKU3P datasheet (DS922) ranges.
# Exit code 0 = PASS, 1 = FAIL, 2 = setup error.

source [file join [file dirname [info script]] .. scripts tcl as02mc04_hw.tcl]

set dev [bsp::open_board]
set failures {}

proc show {label value} { puts [format "INFO: %-28s %s" $label $value] }
proc reg {dev name} { return [get_property REGISTER.$name $dev] }

show "Part"            [get_property PART $dev]
show "IDCODE"          0x[get_property IDCODE_HEX $dev]
show "Device DNA"      [reg $dev EFUSE.FUSE_DNA]
show "USERCODE"        [reg $dev USERCODE]
show "eFUSE USER"      [reg $dev EFUSE.FUSE_USER]
show "eFUSE SECURITY"  [reg $dev EFUSE.FUSE_SECURITY]
show "AES/RSA keys"    "aes=[get_property PROGRAM.IS_AES_PROGRAMMED $dev] rsa=[get_property PROGRAM.IS_RSA_PROGRAMMED $dev]"

set mode [format "%s%s%s" \
    [reg $dev {CONFIG_STATUS.BIT[10]_MODE_PIN_M[2]}] \
    [reg $dev {CONFIG_STATUS.BIT[09]_MODE_PIN_M[1]}] \
    [reg $dev {CONFIG_STATUS.BIT[08]_MODE_PIN_M[0]}]]
# UG570 "Configuration Modes": UltraScale+ mode pin encodings.
set mode_names {001 "Master SPI" 010 "Master BPI" 100 "Slave SelectMAP" 101 "JTAG only" 110 "Master SelectMAP" 111 "Slave Serial"}
set mode_text [expr {[dict exists $mode_names $mode] ? [dict get $mode_names $mode] : "unknown"}]
show "Mode pins M[2:0]"   "$mode ($mode_text)"
show "CONFIG_STATUS"      [reg $dev CONFIG_STATUS]
show "DONE pin"           [reg $dev {CONFIG_STATUS.BIT[14]_DONE_PIN}]
show "INIT_B pin"         [reg $dev {CONFIG_STATUS.BIT[12]_INIT_B_PIN}]
show "CRC error"          [reg $dev {CONFIG_STATUS.BIT[00]_CRC_ERROR}]
show "BOOT_STATUS"        [reg $dev BOOT_STATUS]
show "Boot fallback"      [reg $dev {BOOT_STATUS.BIT[01]_0_FALLBACK}]
show "WBSTAR"             [reg $dev WBSTAR]

if {[reg $dev {CONFIG_STATUS.BIT[15]_IDCODE_ERROR}] ne "0"} { lappend failures "IDCODE error flag set" }

# SYSMON over JTAG works with or without a user design loaded.
set sm [lindex [get_hw_sysmons -of_objects $dev] 0]
refresh_hw_sysmon $sm
set temp [get_property TEMPERATURE $sm]
show "Temperature (C)" $temp
# Recommended operating ranges, XCKU3P -1/-2/-3 (non-L), DS922 Table 1, with a 3 % reading margin.
set rails {VCCINT {0.825 0.876} VCCBRAM {0.825 0.876} VCCAUX {1.746 1.854}}
dict for {rail range} $rails {
    set v [get_property $rail $sm]
    lassign $range lo hi
    set ok [expr {$v >= $lo && $v <= $hi}]
    show "$rail (V)" "$v  [expr {$ok ? "ok" : "OUT OF RANGE"}] (expected $lo..$hi)"
    if {!$ok} { lappend failures "$rail=$v outside $lo..$hi" }
}
if {$temp > 85.0} { lappend failures "temperature $temp C above 85 C" }

puts "INFO: Speed grade is not encoded in a readable register. Enter the DNA at"
puts "INFO:   https://2dbarcode.xilinx.com/scan (AMD Device Lookup) to decode it; see docs/troubleshooting.md."

bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: device_info"
