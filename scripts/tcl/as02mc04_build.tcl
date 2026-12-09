# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Non-project Vivado build helper shared by all examples.
#   bsp::build -top <module> -sources {files} -xdc {board fragments} -extra_xdc {files}
#              -ips {ip tcl scripts} -out <dir> ?-generics {NAME=value ...}?
# Produces <out>/<top>.bit, <top>.ltx (if debug cores), timing/utilisation reports,
# and fails (exit 1) if setup, hold or bus skew timing is not met.

namespace eval bsp {
    variable root [file normalize [file join [file dirname [info script]] .. ..]]
    variable part xcku3p-ffvb676-1-e

    proc build {args} {
        variable root
        variable part
        array set o {-sources {} -xdc {} -extra_xdc {} -ips {} -out build -top {} -generics {}}
        array set o $args
        set out [file normalize $o(-out)]
        file mkdir $out/ip
        # Vivado writes scratch files (.Xil/, clockInfo.txt, router congestion dumps) to the working
        # directory; keep them in the build directory instead of the source tree.
        cd $out

        create_project -in_memory -part $part
        set_property TARGET_LANGUAGE Verilog [current_project]

        foreach ip_tcl $o(-ips) {
            set ::bsp_ip_dir $out/ip
            source $ip_tcl
        }
        foreach ip [get_ips -quiet] {
            set_property GENERATE_SYNTH_CHECKPOINT false [get_files [get_property IP_FILE $ip]]
            generate_target all [get_ips $ip]
        }

        read_verilog -sv $o(-sources)
        read_xdc [file join $root board xdc config.xdc]
        foreach frag $o(-xdc) { read_xdc [file join $root board xdc $frag.xdc] }
        foreach f $o(-extra_xdc) { read_xdc $f }

        set generics {}
        foreach g $o(-generics) { lappend generics -generic $g }
        synth_design -top $o(-top) -part $part {*}$generics
        opt_design
        place_design
        phys_opt_design
        route_design

        report_timing_summary -file $out/timing_summary.rpt
        report_utilization    -file $out/utilization.rpt
        report_drc            -file $out/drc.rpt
        report_clock_interaction -file $out/clock_interaction.rpt
        report_bus_skew       -file $out/bus_skew.rpt

        write_bitstream -force $out/$o(-top).bit
        write_debug_probes -quiet -force $out/$o(-top).ltx

        set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
        set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
        # set_bus_skew (Gray-coded crossings) is not part of WNS/WHS or report_timing_summary.
        set skew_violations [regexp -all {Slack \(VIOLATED\)} [report_bus_skew -return_string]]
        puts "BSP-BUILD: $o(-top) WNS=$wns WHS=$whs bitstream=$out/$o(-top).bit"
        if {$wns < 0 || $whs < 0} {
            puts "BSP-BUILD-ERROR: timing not met"
            exit 1
        }
        if {$skew_violations > 0} {
            puts "BSP-BUILD-ERROR: $skew_violations bus skew constraint(s) not met, see $out/bus_skew.rpt"
            exit 1
        }
    }
}
