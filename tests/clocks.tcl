# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Hardware check of the board clocks and I/O bank voltages using the blinky example.
#   * programs examples/blinky/build/as02mc04_blinky.bit (volatile, over JTAG)
#   * 100 MHz system clock: uptime counter timed against the host clock over GATE_S seconds
#   * SFP 156.25 MHz reference: counted in hardware against the system clock (1 s gate)
#   * PCIe 100 MHz reference: checked when present (or when PCIE_REFCLK=1); absent off-host. Hosts may
#     spread the clock (PCIe CEM: 100 MHz +/-300 ppm, down-spread up to 0.5 %), so its window is lopsided
#   * SYSMON VUSER0/1 = VCCO of HD banks 86 and 87
# Exit 0 = PASS, 1 = FAIL, 2 = setup error.

source [file join [file dirname [info script]] .. scripts tcl as02mc04_hw.tcl]

set root [file normalize [file join [file dirname [info script]] ..]]
set bit  [file join $root examples blinky build as02mc04_blinky.bit]
set gate_s [bsp::env_or CLOCK_GATE_S 20]
set tol_ppm 1000
set failures {}

# Passes when value is within expected + [lo_ppm, hi_ppm].
proc check {name value expected lo_ppm hi_ppm} {
    upvar failures failures
    set ok [bsp::freq_in_window $value $expected $lo_ppm $hi_ppm]
    set err_ppm [expr {(double($value) - $expected) / $expected * 1e6}]
    puts [format "INFO: %-22s %14.0f Hz  expected %.0f  error %+.0f ppm (allowed %+d..%+d)  %s" \
        $name $value $expected $err_ppm [expr {round($lo_ppm)}] [expr {round($hi_ppm)}] [expr {$ok ? "ok" : "FAIL"}]]
    if {!$ok} { lappend failures "$name = $value Hz" }
}

if {![file exists $bit]} { bsp::die "build the example first: make -C examples/blinky" }
set dev [bsp::open_board]
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
set_property FULL_PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device $dev

set ::axi [lindex [get_hw_axis] 0]
if {$::axi eq ""} { bsp::die "no JTAG-to-AXI master found in the design" }
reset_hw_axi $::axi

proc rd {addr} {
    set t [create_hw_axi_txn -force rd_txn $::axi -address [format 0x%08x $addr] -type read]
    run_hw_axi $t
    return [expr {"0x[get_property DATA $t]"}]
}
proc wr {addr value} {
    set t [create_hw_axi_txn -force wr_txn $::axi -address [format 0x%08x $addr] -data [format %08x $value] -type write]
    run_hw_axi $t
}
proc uptime {} {
    set lo [rd 0x14]
    set hi [rd 0x18]
    return [expr {($hi << 32) | $lo}]
}

set id [rd 0x00]
puts [format "INFO: %-22s 0x%08x" "ID" $id]
if {$id != 0x41533032} { lappend failures [format "ID register 0x%08x" $id] }
wr 0x0C 0xC0FFEE42
if {[rd 0x0C] != 0xC0FFEE42} { lappend failures "SCRATCH readback" }
puts [format "INFO: %-22s 0x%08x" "BUILD (USR_ACCESS)" [rd 0x08]]

# System clock against the host clock. Each sample brackets one uptime read with host timestamps.
set t0 [clock microseconds]; set u0 [uptime]; set t0b [clock microseconds]
after [expr {int($gate_s * 1000)}]
set t1 [clock microseconds]; set u1 [uptime]; set t1b [clock microseconds]
set host_s [expr {(($t1 + $t1b) - ($t0 + $t0b)) / 2.0e6}]
set jitter_s [expr {(($t0b - $t0) + ($t1b - $t1)) / 2.0e6}]
set sys_ppm [expr {$tol_ppm + $jitter_s / $host_s * 1e6}]
check "clk_100m (vs host)" [expr {($u1 - $u0) / $host_s}] 100e6 [expr {-$sys_ppm}] $sys_ppm

# Wait for two fresh gate windows so the hardware counters are settled.
set upd [rd 0x24]
while {[rd 0x24] < $upd + 2} { after 200 }
check "sfp_refclk" [rd 0x1C] 156.25e6 [expr {-$tol_ppm}] $tol_ppm
# Off-host (bench riser) there is no PCIe REFCLK; the undriven input buffer then counts noise.
# Set PCIE_REFCLK=1 when the card is in a host slot to make the 100 MHz check mandatory.
set pcie [rd 0x20]
if {[bsp::env_or PCIE_REFCLK 0] || abs($pcie - 100e6) < 1e6} {
    check "pcie_refclk" $pcie 100e6 [expr {-5300 - $tol_ppm}] [expr {300 + $tol_ppm}]
} else {
    puts [format "INFO: %-22s %14d Hz  absent (no host REFCLK; set PCIE_REFCLK=1 in a host)" "pcie_refclk" $pcie]
}

set gpio [rd 0x28]
puts [format "INFO: %-22s btn_reset=%d pcie_perst_n=%d sfp_mod_abs=%d%d sfp_los=%d%d sfp_tx_fault=%d%d" "GPIO_IN" \
    [expr {$gpio & 1}] [expr {($gpio >> 1) & 1}] [expr {($gpio >> 3) & 1}] [expr {($gpio >> 2) & 1}] \
    [expr {($gpio >> 5) & 1}] [expr {($gpio >> 4) & 1}] [expr {($gpio >> 7) & 1}] [expr {($gpio >> 6) & 1}]]

# Bank VCCO through SYSMON VUSER channels (status registers 0x80..0x83).
# UG580: VUSER on an HP bank has a 0..3 V range; on an HD bank the attenuated range is 0..6 V.
set sm [lindex [get_hw_sysmons -of_objects $dev] 0]
refresh_hw_sysmon $sm
foreach {ch bank kind} {0 86 HD 1 87 HD} {
    set raw [expr {"0x[get_hw_sysmon_reg $sm [format 0x%02x [expr {0x80 + $ch}]]]"}]
    set full [expr {$kind eq "HD" ? 6.0 : 3.0}]
    set v [expr {($raw >> 6) / 1024.0 * $full}]
    puts [format "INFO: %-22s raw=0x%04x  %.3f V (%s, %g V full scale)" "VCCO bank $bank" $raw $v $kind $full]
}
puts [format "INFO: %-22s %.1f C" "Temperature" [get_property TEMPERATURE $sm]]

bsp::close_board
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: clocks"
