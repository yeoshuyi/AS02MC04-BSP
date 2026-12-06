# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware test of examples/eth_sfp in transceiver near-end PMA loopback (no modules needed):
#   vivado -mode batch -source eth_sfp.tcl -tclargs <10g|25g>
#   * QPLL0 lock, transceiver reset done and BASE-R block lock on both ports
#   * for several frame lengths: every generated frame is received good, none bad, none lost
#   * negative control: with the RX polarity inverted, no good frames may arrive
# ETH_SECONDS sets the run time per frame length (default 3). Exit 0 = PASS, 1 = FAIL, 2 = setup.

set here [file dirname [file normalize [info script]]]
source [file join $here .. scripts tcl as02mc04_hw.tcl]
source [file join $here .. scripts tcl as02mc04_axi.tcl]

set rate [expr {[llength $argv] ? [lindex $argv 0] : "10g"}]
if {$rate ni {10g 25g}} { bsp::die "rate must be 10g or 25g" }
set bit [file join $here .. examples eth_sfp build $rate as02mc04_eth_sfp.bit]
if {![file exists $bit]} { bsp::die "build the example first: make -C examples/eth_sfp" }
set seconds [bsp::env_or ETH_SECONDS 3]
set example_id [expr {$rate eq "25g" ? 0x45323547 : 0x45313047}]
set line_gbps [expr {$rate eq "25g" ? 25.0 : 10.0}]

# Register map (examples/eth_sfp/rtl/eth_sfp_regs.sv)
set REG_ID 0x00; set REG_EXAMPLE 0x08; set REG_CTRL 0x10; set REG_FRAME_LEN 0x14; set REG_STATUS 0x18
set LOOPBACK_NEAR_PMA [expr {(2 << 4) | (2 << 8)}]
set GT_RESET [expr {1 << 31}]
set RX_POLARITY_BOTH [expr {3 << 14}]
set GEN_BOTH 0x3

proc rd {addr} { return [lindex [bsp::axi::read $addr] 0] }
proc wr {addr value} { bsp::axi::write $addr [list $value] }
proc counters {port} {
    set base [expr {0x20 + 0x10 * $port}]
    return [bsp::axi::read $base 4]
}

set failures {}
proc check {name ok detail} {
    upvar #0 failures failures
    puts [format "INFO: %-40s %s  %s" $name [expr {$ok ? "ok" : "FAIL"}] $detail]
    if {!$ok} { lappend failures $name }
}

proc link_up {ctrl} {
    wr $::REG_CTRL [expr {$ctrl | $::GT_RESET}]
    after 10
    wr $::REG_CTRL $ctrl
    for {set i 0} {$i < 50} {incr i} {
        after 100
        set s [rd $::REG_STATUS]
        if {($s & 0x37) == 0x37} { return $s }
    }
    return [rd $::REG_STATUS]
}

# Runs the generators for $secs seconds and returns per-port {tx ok bad seq} deltas.
proc traffic {ctrl secs} {
    set before [list [counters 0] [counters 1]]
    wr $::REG_CTRL [expr {$ctrl | $::GEN_BOTH}]
    after [expr {int($secs * 1000)}]
    wr $::REG_CTRL $ctrl
    after 100
    set deltas {}
    foreach port {0 1} {
        set d {}
        foreach a [counters $port] b [lindex $before $port] { lappend d [expr {($a - $b) & 0xFFFFFFFF}] }
        lappend deltas $d
    }
    return $deltas
}

set dev [bsp::open_board]
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
set_property FULL_PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device $dev
bsp::axi::use

check "register block identity" [expr {[rd $REG_ID] == 0x41533032 && [rd $REG_EXAMPLE] == $example_id}] ""

set status [link_up $LOOPBACK_NEAR_PMA]
check "QPLL0 lock, reset done" [expr {($status & 0x7) == 0x7}] [format "STATUS=0x%08x" $status]
check "block lock SFP0 / SFP1" [expr {($status & 0x30) == 0x30}] [format "lock=%d%d" \
    [expr {($status >> 4) & 1}] [expr {($status >> 5) & 1}]]

foreach len {60 61 64 67 1514 9000} {
    wr $REG_FRAME_LEN $len
    foreach port {0 1} d [traffic $LOOPBACK_NEAR_PMA $seconds] {
        lassign $d tx ok bad seq
        set gbps [expr {$ok * ($len + 24) * 8 / ($seconds * 1e9)}]
        check "SFP$port $len-byte frames" [expr {$tx > 0 && $ok == $tx && $bad == 0 && $seq == 0}] \
            [format "tx=%d ok=%d bad=%d seq=%d (~%.2f Gb/s of frames)" $tx $ok $bad $seq $gbps]
    }
}

# Negative control: inverted received bits must not produce good frames.
wr $REG_FRAME_LEN 1514
link_up [expr {$LOOPBACK_NEAR_PMA | $RX_POLARITY_BOTH}]
foreach port {0 1} d [traffic [expr {$LOOPBACK_NEAR_PMA | $RX_POLARITY_BOTH}] 1] {
    lassign $d tx ok bad seq
    check "SFP$port inverted RX polarity rejected" [expr {$tx > 0 && $ok == 0}] "tx=$tx ok=$ok bad=$bad"
}

wr $REG_CTRL 0
bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: eth$rate"
