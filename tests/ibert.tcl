# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# GTY bit-error-ratio test of both SFP lanes in near-end PMA loopback (signal never leaves the chip,
# so no module or cable is needed). For each line rate:
#   * program examples/ibert_sfp/build/<rate>/as02mc04_ibert_sfp.bit (volatile, over JTAG)
#   * check QPLL0 of quad 227 is locked
#   * on GTY X0Y15 (SFP0) and X0Y14 (SFP1): near-end PMA loopback, PRBS-31, reset counters,
#     run until MIN_BITS bits are received on every lane, require 0 errors
#   * inject one error per lane to prove the checker counts (negative control)
# Exit 0 = PASS, 1 = FAIL, 2 = setup error.
# Env: IBERT_RATES (default "10.3125 25.0"), IBERT_MIN_BITS (default 1e12).

source [file join [file dirname [info script]] .. scripts tcl as02mc04_hw.tcl]

set root     [file normalize [file join [file dirname [info script]] ..]]
set rates    [bsp::env_or IBERT_RATES "10.3125 25.0"]
set min_bits [expr {double([bsp::env_or IBERT_MIN_BITS 1e12])}]
set lanes    {SFP0 X0Y15 SFP1 X0Y14}
set failures {}

proc sio_commit {objs} {
    commit_hw_sio $objs
    refresh_hw_sio $objs
}

proc link_counts {link} {
    refresh_hw_sio $link
    # RX_RECEIVED_BIT_COUNT is decimal; LOGIC.ERRBIT_COUNT is a zero-padded hex string.
    set bits [get_property RX_RECEIVED_BIT_COUNT $link]
    set errs [expr {"0x[get_property LOGIC.ERRBIT_COUNT $link]"}]
    return [list $bits $errs]
}

proc reset_counters {links} {
    set_property LOGIC.MGT_ERRCNT_RESET_CTRL 1 $links
    commit_hw_sio $links
    set_property LOGIC.MGT_ERRCNT_RESET_CTRL 0 $links
    commit_hw_sio $links
}

set dev [bsp::open_board]
foreach rate $rates {
    set bit [file join $root examples ibert_sfp build $rate as02mc04_ibert_sfp.bit]
    if {![file exists $bit]} { bsp::die "missing $bit; run make -C examples/ibert_sfp" }
    set_property PROGRAM.FILE $bit $dev
    set_property PROBES.FILE {} $dev
    set_property FULL_PROBES.FILE {} $dev
    program_hw_devices $dev
    refresh_hw_device $dev
    puts [format "INFO: === line rate %s Gb/s ===" $rate]

    set pll [get_hw_sio_plls -quiet -filter {NAME =~ "*Quad_227*QPLL_0*"}]
    if {$pll eq ""} { set pll [get_hw_sio_plls -quiet -filter {NAME =~ "*Quad_227*QPLL0*"}] }
    refresh_hw_sio $pll
    set pll_status [get_property STATUS $pll]
    puts [format "INFO: %-10s %s" "QPLL0" $pll_status]
    if {![string match -nocase "*LOCKED*" $pll_status] || [string match -nocase "*NOT*" $pll_status]} {
        lappend failures "$rate: QPLL0 not locked ($pll_status)"
        continue
    }

    set links {}
    foreach {name gt} $lanes {
        set tx [get_hw_sio_txs -filter "NAME =~ *Quad_227*MGT_${gt}*"]
        set rx [get_hw_sio_rxs -filter "NAME =~ *Quad_227*MGT_${gt}*"]
        set l [create_hw_sio_link -description "$name $rate" $tx $rx]
        dict set links $name $l
    }
    set all [dict values $links]
    set_property LOOPBACK {Near-End PMA} $all
    set_property TX_PATTERN {PRBS 31-bit} $all
    set_property RX_PATTERN {PRBS 31-bit} $all
    sio_commit $all
    after 500
    reset_counters $all

    # Negative control: one injected error must be counted on every lane.
    foreach {name l} $links {
        set_property LOGIC.ERR_INJECT_CTRL 1 $l
        commit_hw_sio $l
        set_property LOGIC.ERR_INJECT_CTRL 0 $l
        commit_hw_sio $l
    }
    after 200
    foreach {name l} $links {
        lassign [link_counts $l] bits errs
        puts [format "INFO: %-10s error injection -> %s error(s) counted" $name $errs]
        if {$errs < 1} { lappend failures "$rate $name: injected error not counted" }
    }
    reset_counters $all

    set t0 [clock seconds]
    set timeout_s [expr {int(3 * $min_bits / ($rate * 1e9)) + 30}]
    while {1} {
        set done 1
        foreach l $all { if {[lindex [link_counts $l] 0] < $min_bits} { set done 0 } }
        if {$done || [clock seconds] - $t0 > $timeout_s} { break }
        after 5000
    }
    foreach {name l} $links {
        refresh_hw_sio $l
        lassign [link_counts $l] bits errs
        set ber [expr {$errs == 0 ? 1.0 / max($bits, 1) : double($errs) / max($bits, 1)}]
        set ok [expr {$errs == 0 && $bits >= $min_bits}]
        puts [format "INFO: %-10s %s  status=%-12s bits=%.3e errors=%d BER%s%.2e  %s" $name \
            [dict get {SFP0 X0Y15 SFP1 X0Y14} $name] [get_property STATUS $l] [expr {double($bits)}] $errs \
            [expr {$errs == 0 ? "<" : "="}] $ber [expr {$ok ? "ok" : "FAIL"}]]
        if {!$ok} { lappend failures "$rate $name: bits=$bits errors=$errs" }
    }
    remove_hw_sio_link $all
}

set sm [lindex [get_hw_sysmons -of_objects $dev] 0]
refresh_hw_sysmon $sm
puts [format "INFO: %-10s %.1f C" "Temperature" [get_property TEMPERATURE $sm]]
bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: ibert"
