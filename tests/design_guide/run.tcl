# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Experiments behind docs/design_guide.md. Each variant is synthesised, placed and routed out of context
# on the AS02MC04's part and reported as one "RESULT:" line: primitives used, which registers were
# absorbed into block RAM or DSP slices, and the worst setup slack at the target clock.
#   vivado -mode batch -source run.tcl ?case-pattern?    (all cases ~20 min, no hardware)
#   make -C tests design_guide
set here [file dirname [file normalize [info script]]]
set part xcku3p-ffvb676-1-e

proc count {filter} {
    llength [get_cells -quiet -hierarchical -filter $filter]
}

# How many cells of a type have each register enabled, e.g. "AREG=1/1,MREG=0/1".
proc params {ref names} {
    set cells [get_cells -quiet -hierarchical -filter "REF_NAME == $ref"]
    if {![llength $cells]} { return "-" }
    set out {}
    foreach n $names {
        set on 0
        foreach c $cells { if {[get_property $n $c] > 0} { incr on } }
        lappend out "$n=$on/[llength $cells]"
    }
    return [join $out ,]
}

set only [expr {[llength $::argv] ? [lindex $::argv 0] : "*"}]

proc run_case {name top period generics {synth_opts {}} {phys_opts {}}} {
    global here part only
    if {![string match $only $name]} { return }
    create_project -in_memory -part $part
    read_verilog -sv [file join $here rtl $top.sv]
    # Constraints are read before synthesis, as in a normal flow: synthesis retiming needs the clock.
    # The ports are timed as if registered neighbours drive and capture them.
    set xdc [file normalize $name.xdc]
    set f [open $xdc w]
    puts $f "create_clock -period $period -name clk \[get_ports clk\]"
    puts $f "set_input_delay 0 -clock clk \[get_ports -filter {DIRECTION == IN && NAME != clk}\]"
    puts $f "set_output_delay 0 -clock clk \[all_outputs\]"
    close $f
    read_xdc -mode out_of_context $xdc
    set g {}
    foreach {k v} $generics { lappend g -generic $k=$v }
    synth_design -top $top -part $part -mode out_of_context {*}$g {*}$synth_opts
    opt_design
    place_design
    phys_opt_design {*}$phys_opts
    route_design
    set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
    set row [list case=$name period_ns=$period \
        lut=[count {REF_NAME =~ LUT*}] \
        srl=[count {REF_NAME =~ SRL*}] \
        ff=[count {PRIMITIVE_GROUP == REGISTER}] \
        ff_async=[count {REF_NAME == FDCE || REF_NAME == FDPE}] \
        bram=[count {REF_NAME == RAMB36E2 || REF_NAME == RAMB18E2}] \
        bram_regs=[params RAMB36E2 {DOA_REG DOB_REG}] \
        dsp=[count {REF_NAME == DSP48E2}] \
        dsp_regs=[params DSP48E2 {AREG BREG MREG PREG}] \
        wns=[expr {$wns eq {} ? {none} : [format %.3f $wns]}]]
    puts "RESULT: [join $row { }]"
    close_project
}

# 1. Resets on a delay line: SRL inference.
foreach rst {0 1 2} {
    run_case delay_rst$rst dg_delay_line 2.0 [list DEPTH 32 RST $rst]
}
# 2. Block RAM output register: absorbed only with no reset or a synchronous one.
run_case bram_reg0 dg_bram_read 2.0 {OUT_REGS 0 RST 0}
foreach rst {0 1 2} {
    run_case bram_reg1_rst$rst dg_bram_read 2.0 [list OUT_REGS 1 RST $rst]
}
# 3. DSP48E2 pipelining and reset style.
foreach stages {0 1 2} {
    run_case dsp_stages${stages} dg_dsp_mac 1.6 [list STAGES $stages RST 0]
}
run_case dsp_stages2_rst1 dg_dsp_mac 1.6 {STAGES 2 RST 1}
run_case dsp_stages2_rst2 dg_dsp_mac 1.6 {STAGES 2 RST 2}
# 4. Register retiming instead of hyper-registers.
run_case retime_off   dg_retime 2.5 {OUT_REGS 3}
run_case retime_synth dg_retime 2.5 {OUT_REGS 3} {-global_retiming on}
run_case retime_phys  dg_retime 2.5 {OUT_REGS 3} {} {-retime}
run_case retime_lut_off   dg_retime_lut 2.0 {ROUNDS 8 OUT_REGS 3}
run_case retime_lut_synth dg_retime_lut 2.0 {ROUNDS 8 OUT_REGS 3} {-global_retiming on}
run_case retime_lut_phys  dg_retime_lut 2.0 {ROUNDS 8 OUT_REGS 3} {} {-retime}
puts "PASS: design_guide experiments"
