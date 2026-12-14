# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Shared Vivado hardware-manager helpers for the AS02MC04 board.
# Every hardware script sources this file so that:
#   * the JTAG cable is chosen explicitly (JTAG_SERIAL) or by finding exactly one XCKU3P, never "the first one",
#   * the target is refused unless its IDCODE is the XCKU3P (0x04A63093),
#   * the JTAG clock is conservative (the stock image's debug hub is flaky at 15 MHz).
#
# Environment overrides:
#   JTAG_SERIAL  cable serial (default: auto-detect; must then find exactly one XCKU3P on all cables)
#   JTAG_FREQ    TCK in Hz (default 6000000)
#   HW_SERVER    hw_server URL (default localhost:3121)

namespace eval bsp {
    variable expected_idcode "04A63093"
    variable part_name       "xcku3p"

    proc env_or {name default} {
        if {[info exists ::env($name)] && $::env($name) ne ""} {
            return $::env($name)
        }
        return $default
    }

    proc log {msg} { puts "BSP: $msg" }

    # 1 if value lies within nominal + [lo_ppm, hi_ppm]. Scaled up rather than divided, so the edges
    # are exact for whole-Hz values. Plain Tcl, usable outside Vivado.
    proc freq_in_window {value nominal lo_ppm hi_ppm} {
        set v [expr {double($value) * 1e6}]
        return [expr {$v >= $nominal * (1e6 + $lo_ppm) && $v <= $nominal * (1e6 + $hi_ppm)}]
    }

    # Allowed PCIe reference clock window in ppm, as {lo hi}: PCIe CEM 100 MHz +/-300 ppm plus
    # spread-spectrum down-spread of up to 0.5 %, widened by the measurement margin.
    proc pcie_refclk_window {margin_ppm} {
        return [list [expr {-5300 - $margin_ppm}] [expr {300 + $margin_ppm}]]
    }

    proc die {msg} {
        puts "BSP-ERROR: $msg"
        exit 2
    }

    # Return the targets whose chain contains an XCKU3P. Opens/closes each target briefly (read-only).
    proc find_board_targets {freq} {
        variable expected_idcode
        set hits {}
        foreach t [get_hw_targets -quiet] {
            set_property PARAM.FREQUENCY $freq $t
            if {[catch {open_hw_target $t}]} { continue }
            foreach d [get_hw_devices -quiet] {
                if {[string equal -nocase [get_property IDCODE_HEX $d] $expected_idcode]} { lappend hits $t; break }
            }
            close_hw_target
        }
        return $hits
    }

    # Connect to hw_server and open the AS02MC04 target. Returns the hw_device.
    proc open_board {} {
        variable expected_idcode
        set serial [env_or JTAG_SERIAL ""]
        set freq   [env_or JTAG_FREQ 6000000]
        set url    [env_or HW_SERVER localhost:3121]

        open_hw_manager
        connect_hw_server -url $url -allow_non_jtag
        if {$serial eq ""} {
            set targets [find_board_targets $freq]
            if {[llength $targets] != 1} {
                die "auto-detect needs exactly one cable with an XCKU3P, found [llength $targets]: $targets. Set JTAG_SERIAL."
            }
        } else {
            set targets [get_hw_targets -quiet "*/$serial*"]
            if {[llength $targets] != 1} {
                die "expected exactly one JTAG target with serial '$serial', found: [get_hw_targets -quiet]"
            }
        }
        set t [lindex $targets 0]
        set_property PARAM.FREQUENCY $freq $t
        open_hw_target $t

        set devs [get_hw_devices -quiet]
        set ids {}
        foreach d $devs { lappend ids "[get_property PART $d]=0x[get_property IDCODE_HEX $d]" }
        log "target $t  TCK=[get_property PARAM.FREQUENCY $t] Hz  chain: $ids"

        set match {}
        foreach d $devs {
            if {[string equal -nocase [get_property IDCODE_HEX $d] $expected_idcode]} { lappend match $d }
        }
        if {[llength $match] != 1} {
            close_hw_target
            die "target '$serial' is not an AS02MC04 (need one XCKU3P, IDCODE 0x$expected_idcode). Refusing to touch it."
        }
        set dev [lindex $match 0]
        current_hw_device $dev
        refresh_device $dev
        return $dev
    }

    # The factory image contains a debug hub that returns corrupt data over BSCAN.
    # Vivado still fills in the configuration/eFUSE properties, so a failed probe scan is only a warning.
    proc refresh_device {dev} {
        if {[catch {refresh_hw_device -update_hw_probes false $dev} err]} {
            log "WARNING: debug-core scan failed (expected with the factory image): [lindex [split $err \n] 0]"
        }
    }

    proc close_board {} {
        catch {close_hw_target}
        catch {disconnect_hw_server}
        catch {close_hw_manager}
    }
}
