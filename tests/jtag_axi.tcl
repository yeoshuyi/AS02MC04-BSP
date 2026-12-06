# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware test of examples/jtag_axi_bridge: JTAG-to-AXI4 master -> 64 KiB AXI4 block RAM.
#   * single-word write/read
#   * burst write, checked word by word with single reads (proves beat order), and burst read back
#   * a burst crossing a 4 KiB boundary (split by the helper library)
#   * random-data memory test over the whole 64 KiB
#   * aliasing: the RAM repeats every 64 KiB
# Exit 0 = PASS, 1 = FAIL, 2 = setup error.

set here [file dirname [file normalize [info script]]]
source [file join $here .. scripts tcl as02mc04_hw.tcl]
source [file join $here .. scripts tcl as02mc04_axi.tcl]

set bit [file join $here .. examples jtag_axi_bridge build as02mc04_jtag_axi_bridge.bit]
if {![file exists $bit]} { bsp::die "build the example first: make -C examples/jtag_axi_bridge" }
set failures {}
proc expect {name got want} {
    upvar failures failures
    set ok [expr {$got eq $want}]
    puts [format "INFO: %-34s %s" $name [expr {$ok ? "ok" : "FAIL (got $got, want $want)"}]]
    if {!$ok} { lappend failures $name }
}
proc hexlist {l} { set o {}; foreach w $l { lappend o [format 0x%08x $w] }; return $o }

set dev [bsp::open_board]
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
set_property FULL_PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device $dev
bsp::axi::use

bsp::axi::write 0x10 {0x12345678}
expect "single write/read" [hexlist [bsp::axi::read 0x10]] {0x12345678}

set burst {0x11111111 0x22222222 0x33333333 0x44444444 0x55555555 0x66666666 0x77777777 0x88888888}
bsp::axi::write 0x100 $burst
set singles {}
for {set i 0} {$i < 8} {incr i} { lappend singles {*}[bsp::axi::read [expr {0x100 + 4 * $i}]] }
expect "burst write, single reads (order)" [hexlist $singles] [hexlist $burst]
expect "burst read (order)" [hexlist [bsp::axi::read 0x100 8]] [hexlist $burst]

set cross {}
for {set i 0} {$i < 16} {incr i} { lappend cross [expr {0xC0DE0000 + $i}] }
bsp::axi::write 0xFE0 $cross
expect "burst across 4 KiB boundary" [hexlist [bsp::axi::read 0xFE0 16]] [hexlist $cross]

set t0 [clock milliseconds]
set errs [bsp::axi::memtest 0 65536 7]
set dt [expr {([clock milliseconds] - $t0) / 1000.0}]
expect "memtest 64 KiB random" $errs 0
puts [format "INFO: %-34s %.1f s for 64 KiB write + read (%.1f KiB/s)" "memtest throughput" $dt [expr {128.0 / $dt}]]

bsp::axi::write 0x20 {0xA5A5A5A5}
expect "alias at +64 KiB" [hexlist [bsp::axi::read 0x10020]] {0xa5a5a5a5}

bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: jtag_axi"
