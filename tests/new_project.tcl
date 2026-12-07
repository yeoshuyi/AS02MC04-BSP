# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Creates an RTL and a block-design project with scripts/new_project.tcl, then runs synthesis and
# implementation of each and checks timing. No hardware needed (~10 min).
#   vivado -mode batch -source new_project.tcl -tclargs <work dir> ?flows?   (default: rtl bd)
# Exit 0 = PASS, 1 = FAIL.
set here [file dirname [file normalize [info script]]]
set work [file normalize [lindex $::argv 0]]
set flows [expr {[llength $::argv] > 1 ? [lrange $::argv 1 end] : {rtl bd}}]
# Load the procedures only: with arguments, new_project.tcl would also run its batch entry point.
set ::argv {}
source [file join $here .. scripts new_project.tcl]
set failures {}
foreach flow $flows {
    set name as02mc04_${flow}
    as02mc04::new_project -name $name -dir $work -flow $flow -force 1
    launch_runs impl_1 -jobs 8
    wait_on_run impl_1
    set status [get_property STATUS [get_runs impl_1]]
    if {![string match "*Complete*" $status]} {
        lappend failures "$flow: implementation did not complete ($status)"
        close_project
        continue
    }
    open_run impl_1
    set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
    set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
    set unplaced [llength [get_ports -quiet -filter {LOC == ""}]]
    puts "INFO: $flow top=[get_property top [current_fileset]] WNS=$wns WHS=$whs unplaced_ports=$unplaced"
    if {$wns < 0 || $whs < 0} { lappend failures "$flow: timing not met" }
    if {$unplaced} { lappend failures "$flow: $unplaced ports without a pin" }
    close_project
}
if {[llength $failures]} {
    foreach f $failures { puts "FAIL: $f" }
    exit 1
}
puts "PASS: new_project ([join $flows {, }])"
