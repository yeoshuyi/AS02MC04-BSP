// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Testbench wrapper: bsp_axil_demux with three slaves split into separate m<n>_axil_* ports.

`default_nettype none

module tb_bsp_axil_demux (
    input  wire          clk,
    input  wire          rst,
    input  wire  [31:0]  s_axil_awaddr,
    input  wire          s_axil_awvalid,
    output logic         s_axil_awready,
    input  wire  [31:0]  s_axil_wdata,
    input  wire  [3:0]   s_axil_wstrb,
    input  wire          s_axil_wvalid,
    output logic         s_axil_wready,
    output logic [1:0]   s_axil_bresp,
    output logic         s_axil_bvalid,
    input  wire          s_axil_bready,
    input  wire  [31:0]  s_axil_araddr,
    input  wire          s_axil_arvalid,
    output logic         s_axil_arready,
    output logic [31:0]  s_axil_rdata,
    output logic [1:0]   s_axil_rresp,
    output logic         s_axil_rvalid,
    input  wire          s_axil_rready,
    output logic [11:0]  m0_axil_awaddr,
    output logic         m0_axil_awvalid,
    output logic [31:0]  m0_axil_wdata,
    output logic [3:0]   m0_axil_wstrb,
    output logic         m0_axil_wvalid,
    output logic         m0_axil_bready,
    output logic [11:0]  m0_axil_araddr,
    output logic         m0_axil_arvalid,
    output logic         m0_axil_rready,
    input  wire          m0_axil_awready,
    input  wire          m0_axil_wready,
    input  wire  [1:0]   m0_axil_bresp,
    input  wire          m0_axil_bvalid,
    input  wire          m0_axil_arready,
    input  wire  [31:0]  m0_axil_rdata,
    input  wire  [1:0]   m0_axil_rresp,
    input  wire          m0_axil_rvalid,
    output logic [11:0]  m1_axil_awaddr,
    output logic         m1_axil_awvalid,
    output logic [31:0]  m1_axil_wdata,
    output logic [3:0]   m1_axil_wstrb,
    output logic         m1_axil_wvalid,
    output logic         m1_axil_bready,
    output logic [11:0]  m1_axil_araddr,
    output logic         m1_axil_arvalid,
    output logic         m1_axil_rready,
    input  wire          m1_axil_awready,
    input  wire          m1_axil_wready,
    input  wire  [1:0]   m1_axil_bresp,
    input  wire          m1_axil_bvalid,
    input  wire          m1_axil_arready,
    input  wire  [31:0]  m1_axil_rdata,
    input  wire  [1:0]   m1_axil_rresp,
    input  wire          m1_axil_rvalid,
    output logic [11:0]  m2_axil_awaddr,
    output logic         m2_axil_awvalid,
    output logic [31:0]  m2_axil_wdata,
    output logic [3:0]   m2_axil_wstrb,
    output logic         m2_axil_wvalid,
    output logic         m2_axil_bready,
    output logic [11:0]  m2_axil_araddr,
    output logic         m2_axil_arvalid,
    output logic         m2_axil_rready,
    input  wire          m2_axil_awready,
    input  wire          m2_axil_wready,
    input  wire  [1:0]   m2_axil_bresp,
    input  wire          m2_axil_bvalid,
    input  wire          m2_axil_arready,
    input  wire  [31:0]  m2_axil_rdata,
    input  wire  [1:0]   m2_axil_rresp,
    input  wire          m2_axil_rvalid
);

    wire [35:0]  m_awaddr;
    wire [2:0]   m_awvalid;
    wire [95:0]  m_wdata;
    wire [11:0]  m_wstrb;
    wire [2:0]   m_wvalid;
    wire [2:0]   m_bready;
    wire [35:0]  m_araddr;
    wire [2:0]   m_arvalid;
    wire [2:0]   m_rready;
    wire [2:0]   m_awready;
    wire [2:0]   m_wready;
    wire [5:0]   m_bresp;
    wire [2:0]   m_bvalid;
    wire [2:0]   m_arready;
    wire [95:0]  m_rdata;
    wire [5:0]   m_rresp;
    wire [2:0]   m_rvalid;
    assign m0_axil_awaddr = m_awaddr[11:0];
    assign m0_axil_awvalid = m_awvalid[0];
    assign m0_axil_wdata = m_wdata[31:0];
    assign m0_axil_wstrb = m_wstrb[3:0];
    assign m0_axil_wvalid = m_wvalid[0];
    assign m0_axil_bready = m_bready[0];
    assign m0_axil_araddr = m_araddr[11:0];
    assign m0_axil_arvalid = m_arvalid[0];
    assign m0_axil_rready = m_rready[0];
    assign m1_axil_awaddr = m_awaddr[23:12];
    assign m1_axil_awvalid = m_awvalid[1];
    assign m1_axil_wdata = m_wdata[63:32];
    assign m1_axil_wstrb = m_wstrb[7:4];
    assign m1_axil_wvalid = m_wvalid[1];
    assign m1_axil_bready = m_bready[1];
    assign m1_axil_araddr = m_araddr[23:12];
    assign m1_axil_arvalid = m_arvalid[1];
    assign m1_axil_rready = m_rready[1];
    assign m2_axil_awaddr = m_awaddr[35:24];
    assign m2_axil_awvalid = m_awvalid[2];
    assign m2_axil_wdata = m_wdata[95:64];
    assign m2_axil_wstrb = m_wstrb[11:8];
    assign m2_axil_wvalid = m_wvalid[2];
    assign m2_axil_bready = m_bready[2];
    assign m2_axil_araddr = m_araddr[35:24];
    assign m2_axil_arvalid = m_arvalid[2];
    assign m2_axil_rready = m_rready[2];
    assign m_awready = {m2_axil_awready, m1_axil_awready, m0_axil_awready};
    assign m_wready = {m2_axil_wready, m1_axil_wready, m0_axil_wready};
    assign m_bresp = {m2_axil_bresp, m1_axil_bresp, m0_axil_bresp};
    assign m_bvalid = {m2_axil_bvalid, m1_axil_bvalid, m0_axil_bvalid};
    assign m_arready = {m2_axil_arready, m1_axil_arready, m0_axil_arready};
    assign m_rdata = {m2_axil_rdata, m1_axil_rdata, m0_axil_rdata};
    assign m_rresp = {m2_axil_rresp, m1_axil_rresp, m0_axil_rresp};
    assign m_rvalid = {m2_axil_rvalid, m1_axil_rvalid, m0_axil_rvalid};

    bsp_axil_demux #(.SLAVES(3), .ADDR_W(32), .WINDOW_W(12)) dut (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(s_axil_awaddr), .s_axil_awvalid(s_axil_awvalid), .s_axil_awready(s_axil_awready), .s_axil_wdata(s_axil_wdata),
        .s_axil_wstrb(s_axil_wstrb), .s_axil_wvalid(s_axil_wvalid), .s_axil_wready(s_axil_wready), .s_axil_bresp(s_axil_bresp),
        .s_axil_bvalid(s_axil_bvalid), .s_axil_bready(s_axil_bready), .s_axil_araddr(s_axil_araddr), .s_axil_arvalid(s_axil_arvalid),
        .s_axil_arready(s_axil_arready), .s_axil_rdata(s_axil_rdata), .s_axil_rresp(s_axil_rresp), .s_axil_rvalid(s_axil_rvalid),
        .s_axil_rready(s_axil_rready), .m_axil_awaddr(m_awaddr), .m_axil_awvalid(m_awvalid), .m_axil_wdata(m_wdata),
        .m_axil_wstrb(m_wstrb), .m_axil_wvalid(m_wvalid), .m_axil_bready(m_bready), .m_axil_araddr(m_araddr),
        .m_axil_arvalid(m_arvalid), .m_axil_rready(m_rready), .m_axil_awready(m_awready), .m_axil_wready(m_wready),
        .m_axil_bresp(m_bresp), .m_axil_bvalid(m_bvalid), .m_axil_arready(m_arready), .m_axil_rdata(m_rdata),
        .m_axil_rresp(m_rresp), .m_axil_rvalid(m_rvalid)
    );

endmodule

`default_nettype wire
