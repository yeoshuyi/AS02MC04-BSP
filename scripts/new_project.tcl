# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# Creates a Vivado project for the AS02MC04, ready to open in the GUI.
#
#   vivado -mode batch -source scripts/new_project.tcl -tclargs <name> <dir> ?rtl|bd?
#   make new-project NAME=<name> DIR=<dir> ?FLOW=rtl|bd?
#
# or, from the Vivado Tcl console:
#
#   source <bsp>/scripts/new_project.tcl
#   as02mc04::new_project -name my_design -dir ~/work -flow bd
#
# Both flows select the AS02MC04 board part (board/board_files) and copy the BSP's configuration
# constraints (SPI x4 boot, compression, over-temperature shutdown) into the project.
#   rtl  a SystemVerilog top level (100 MHz clock, all LEDs, reset button) with its pin constraints
#   bd   an IP integrator block design built from the board interfaces: clocking wizard on the
#        100 MHz clock, reset from SW1, and an AXI GPIO on the four user LEDs, driven by a JTAG-to-AXI
#        master so the LEDs can be written from the Hardware Manager. Pins come from the board files.

namespace eval as02mc04 {
    variable root  [file normalize [file join [file dirname [info script]] ..]]
    variable part  xcku3p-ffvb676-1-e
    variable board as02mc04-bsp:as02mc04:part0:1.0

    proc new_project {args} {
        variable root
        variable part
        variable board
        array set o {-name {} -dir {} -flow rtl -force 0}
        array set o $args
        if {$o(-name) eq {} || $o(-dir) eq {}} { error "usage: new_project -name <name> -dir <dir> ?-flow rtl|bd?" }
        if {$o(-flow) ni {rtl bd}} { error "-flow must be rtl or bd, not '$o(-flow)'" }

        set dir [file normalize [file join $o(-dir) $o(-name)]]
        if {[file exists $dir] && !$o(-force)} { error "$dir already exists" }

        set_param board.repoPaths [concat [list [file join $root board board_files]] [get_param board.repoPaths]]
        create_project $o(-name) $dir -part $part {*}[expr {$o(-force) ? {-force} : {}}]
        set_property board_part $board [current_project]
        set_property target_language Verilog [current_project]

        import_files -fileset constrs_1 -norecurse [file join $root board xdc config.xdc]
        if {$o(-flow) eq "rtl"} {
            rtl_top $o(-name) $dir
        } else {
            block_design
        }
        update_compile_order -fileset sources_1
        puts "AS02MC04: created $o(-flow) project $dir/$o(-name).xpr"
        return $dir/$o(-name).xpr
    }

    # A top level that uses every LED and the reset button, so the constraints have no unused ports.
    proc rtl_top {name dir} {
        variable root
        file mkdir $dir/src
        set top $dir/src/$name.sv
        set f [open $top w]
        puts $f [string map [list @NAME@ $name] {// AS02MC04 top level created by the AS02MC04 BSP (scripts/new_project.tcl).

`default_nettype none

module @NAME@ (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,
    input  wire        btn_reset,     // SW1, low when pressed

    output logic [3:0] led,           // DS6..DS9
    output logic       led_r,         // bicolour LED C1, red
    output logic       led_g,         // bicolour LED C1, green
    output logic       led_hb,        // DS5
    output logic [1:0] sfp_led        // DS3, DS2
);

    wire clk_ibuf, clk;
    IBUFDS ibufds_clk (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_ibuf));
    BUFG   bufg_clk   (.I(clk_ibuf), .O(clk));

    // The button is asynchronous: synchronise it before use.
    (* ASYNC_REG = "TRUE" *) logic [1:0] rst_sync = 2'b11;
    always_ff @(posedge clk) begin
        rst_sync <= {rst_sync[0], !btn_reset};
    end
    wire rst = rst_sync[1];

    logic [27:0] count = '0;
    always_ff @(posedge clk) begin
        if (rst) begin
            count <= '0;
        end else begin
            count <= count + 1'b1;
        end
    end

    // Replace with your design.
    assign led     = count[27:24];
    assign led_hb  = count[26];
    assign led_g   = !rst;
    assign led_r   = rst;
    assign sfp_led = 2'b00;

endmodule

`default_nettype wire}]
        close $f
        add_files -norecurse $top
        set_property file_type SystemVerilog [get_files $top]
        set_property top $name [current_fileset]
        foreach frag {clk_sys led button} {
            import_files -fileset constrs_1 -norecurse [file join $root board xdc $frag.xdc]
        }
    }

    proc block_design {} {
        set bd system
        create_bd_design $bd

        set clk [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clk_wiz]
        apply_board_connection -board_interface sys_diff_clock -ip_intf clk_wiz/CLK_IN1_D -diagram $bd
        set_property -dict {CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 100.000 CONFIG.USE_RESET false} $clk

        set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset sys_reset]
        apply_board_connection -board_interface reset -ip_intf sys_reset/ext_reset -diagram $bd
        connect_bd_net [get_bd_pins clk_wiz/clk_out1] [get_bd_pins sys_reset/slowest_sync_clk]
        connect_bd_net [get_bd_pins clk_wiz/locked]   [get_bd_pins sys_reset/dcm_locked]

        create_bd_cell -type ip -vlnv xilinx.com:ip:jtag_axi jtag_axi
        set_property CONFIG.PROTOCOL 2 [get_bd_cells jtag_axi]
        set gpio [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio led_gpio]
        apply_board_connection -board_interface led_4bits -ip_intf led_gpio/GPIO -diagram $bd
        connect_bd_intf_net [get_bd_intf_pins jtag_axi/M_AXI] [get_bd_intf_pins led_gpio/S_AXI]
        foreach pin {jtag_axi/aclk led_gpio/s_axi_aclk} {
            connect_bd_net [get_bd_pins clk_wiz/clk_out1] [get_bd_pins $pin]
        }
        foreach pin {jtag_axi/aresetn led_gpio/s_axi_aresetn} {
            connect_bd_net [get_bd_pins sys_reset/peripheral_aresetn] [get_bd_pins $pin]
        }
        assign_bd_address -target_address_space /jtag_axi/Data [get_bd_addr_segs led_gpio/S_AXI/Reg] \
            -offset 0x40000000 -range 64K

        validate_bd_design
        save_bd_design
        set bd_file [get_files $bd.bd]
        generate_target all $bd_file
        set wrapper [make_wrapper -files $bd_file -top]
        add_files -norecurse $wrapper
        set_property top ${bd}_wrapper [current_fileset]
    }
}

# Batch use: vivado -mode batch -source new_project.tcl -tclargs <name> <dir> ?rtl|bd?
if {[info exists ::argv] && [llength $::argv] >= 2 && [string match *new_project.tcl [info script]]} {
    lassign $::argv name dir flow
    if {$flow eq {}} { set flow rtl }
    if {[catch {as02mc04::new_project -name $name -dir $dir -flow $flow} err]} {
        puts "AS02MC04-ERROR: $err"
        exit 1
    }
}
