# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Small helpers around Vivado's hw_axi commands for designs with an AMD JTAG-to-AXI master.
# Load a design first (bsp::open_board + program), then:
#   bsp::axi::use ?index|lite|full?       pick the JTAG-to-AXI master by position (default: the first)
#                                         or protocol; an AXI4-Lite master gets single-beat transfers
#   bsp::axi::read  addr ?words?          -> list of 32-bit words (INCR burst when words > 1)
#   bsp::axi::write addr words            write a list of 32-bit words (INCR burst when > 1)
#   bsp::axi::memtest base bytes ?seed?   write/read-back random data in bursts, returns error count
# Addresses and words are integers (any Tcl integer notation). Bursts are split at 256 beats and at
# 4 KiB boundaries, as AXI4 requires.

namespace eval bsp::axi {
    variable master ""
    variable max_beats 256
}

proc bsp::axi::use {{which 0}} {
    variable master
    if {[string is integer -strict $which]} {
        set master [lindex [get_hw_axis] $which]
    } else {
        set master ""
        foreach m [get_hw_axis] {
            set lite [string match -nocase "*lite*" [get_property PROTOCOL $m]]
            if {($which eq "lite") == $lite} { set master $m; break }
        }
    }
    if {$master eq ""} { bsp::die "no JTAG-to-AXI master '$which' in the loaded design" }
    reset_hw_axi $master
    variable max_beats [expr {[string match -nocase "*lite*" [get_property PROTOCOL $master]] ? 1 : 256}]
    return $master
}

# Split [addr, addr + 4*words) into chunks that respect the burst length and 4 KiB boundary rules.
proc bsp::axi::chunks {addr words} {
    variable max_beats
    set out {}
    while {$words > 0} {
        set to_4k [expr {(0x1000 - ($addr & 0xFFF)) / 4}]
        set n [expr {min($words, $max_beats, $to_4k)}]
        lappend out $addr $n
        set addr  [expr {$addr + 4 * $n}]
        set words [expr {$words - $n}]
    }
    return $out
}

proc bsp::axi::txn {type addr n {data ""}} {
    variable master
    set args [list -force bsp_axi_txn $master -type $type -address [format %08x $addr] -len $n]
    if {$n > 1} { lappend args -burst INCR }
    if {$type eq "write"} { lappend args -data $data }
    set t [create_hw_axi_txn {*}$args]
    # No -quiet: it would also swallow a failed transaction and leave stale DATA to be read.
    run_hw_axi $t
    return $t
}

# hw_axi DATA strings hold the last beat in the most significant position.
proc bsp::axi::read {addr {words 1}} {
    set out {}
    foreach {a n} [chunks $addr $words] {
        set hex [get_property DATA [txn read $a $n]]
        for {set i [expr {$n - 1}]} {$i >= 0} {incr i -1} {
            lappend out [expr {"0x[string range $hex [expr {8 * $i}] [expr {8 * $i + 7}]]"}]
        }
    }
    return $out
}

proc bsp::axi::write {addr words} {
    set pos 0
    foreach {a n} [chunks $addr [llength $words]] {
        set hex ""
        for {set i [expr {$pos + $n - 1}]} {$i >= $pos} {incr i -1} {
            append hex [format %08x [lindex $words $i]]
        }
        txn write $a $n $hex
        incr pos $n
    }
}

proc bsp::axi::memtest {base bytes {seed 1}} {
    expr {srand($seed)}
    set words [expr {$bytes / 4}]
    set pattern {}
    for {set i 0} {$i < $words} {incr i} { lappend pattern [expr {int(rand() * 0x100000000)}] }
    write $base $pattern
    set back [read $base $words]
    set errors 0
    foreach w $pattern r $back { if {$w != $r} { incr errors } }
    return $errors
}
