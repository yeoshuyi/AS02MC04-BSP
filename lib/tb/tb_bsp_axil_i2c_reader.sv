// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Testbench wrapper: two open-drain I2C buses, each the wired AND of the reader, a target model
// (dev_*_o) and a clock-stretch input. The stretch timeout is shortened to 50 us so tests can hit it.

`default_nettype none

module tb_bsp_axil_i2c_reader (
    input  wire         clk,
    input  wire         rst,

    input  wire  [11:0] s_axil_awaddr,
    input  wire         s_axil_awvalid,
    output logic        s_axil_awready,
    input  wire  [31:0] s_axil_wdata,
    input  wire  [3:0]  s_axil_wstrb,
    input  wire         s_axil_wvalid,
    output logic        s_axil_wready,
    output logic [1:0]  s_axil_bresp,
    output logic        s_axil_bvalid,
    input  wire         s_axil_bready,
    input  wire  [11:0] s_axil_araddr,
    input  wire         s_axil_arvalid,
    output logic        s_axil_arready,
    output logic [31:0] s_axil_rdata,
    output logic [1:0]  s_axil_rresp,
    output logic        s_axil_rvalid,
    input  wire         s_axil_rready,

    output logic        scl0,
    output logic        sda0,
    input  wire         dev0_scl_o,
    input  wire         dev0_sda_o,
    input  wire         stretch0,
    output logic        scl1,
    output logic        sda1,
    input  wire         dev1_scl_o,
    input  wire         dev1_sda_o
);

    logic [1:0] scl_drive_low, sda_drive_low;

    assign scl0 = !scl_drive_low[0] && dev0_scl_o && !stretch0;
    assign sda0 = !sda_drive_low[0] && dev0_sda_o;
    assign scl1 = !scl_drive_low[1] && dev1_scl_o;
    assign sda1 = !sda_drive_low[1] && dev1_sda_o;

    bsp_axil_i2c_reader #(.BUSES(2), .CLK_HZ(100_000_000), .I2C_HZ(1_000_000), .STRETCH_US(50)) dut (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(s_axil_awaddr), .s_axil_awvalid(s_axil_awvalid), .s_axil_awready(s_axil_awready),
        .s_axil_wdata(s_axil_wdata), .s_axil_wstrb(s_axil_wstrb), .s_axil_wvalid(s_axil_wvalid),
        .s_axil_wready(s_axil_wready), .s_axil_bresp(s_axil_bresp), .s_axil_bvalid(s_axil_bvalid),
        .s_axil_bready(s_axil_bready), .s_axil_araddr(s_axil_araddr), .s_axil_arvalid(s_axil_arvalid),
        .s_axil_arready(s_axil_arready), .s_axil_rdata(s_axil_rdata), .s_axil_rresp(s_axil_rresp),
        .s_axil_rvalid(s_axil_rvalid), .s_axil_rready(s_axil_rready),
        .scl_i({scl1, scl0}), .sda_i({sda1, sda0}),
        .scl_drive_low(scl_drive_low), .sda_drive_low(sda_drive_low)
    );

endmodule

`default_nettype wire
