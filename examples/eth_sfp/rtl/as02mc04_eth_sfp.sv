// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R or 25GBASE-R Ethernet on both SFP cages of the AS02MC04 (eth_sfp_ports.sv), controlled
// from Vivado through the JTAG-to-AXI master. Transceiver loopback modes allow a test without
// modules or cables (tests/eth_sfp.tcl).

`default_nettype none

module as02mc04_eth_sfp #(
    parameter int unsigned DATA_W = 64
) (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,
    input  wire        sfp_refclk_p,
    input  wire        sfp_refclk_n,

    input  wire  [1:0] sfp_rx_p,
    input  wire  [1:0] sfp_rx_n,
    output logic [1:0] sfp_tx_p,
    output logic [1:0] sfp_tx_n,

    input  wire  [1:0] sfp_mod_abs,
    input  wire  [1:0] sfp_los,
    input  wire  [1:0] sfp_tx_fault,

    output logic [1:0] sfp_led,
    output logic       led_hb
);

    // ------------------------------------------------------------------ system clock and reset
    wire clk_100m_ibuf, clk;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk));

    logic [15:0] por_sr = '1;
    always_ff @(posedge clk) begin
        por_sr <= {por_sr[14:0], 1'b0};
    end
    wire rst = por_sr[15];

    // ------------------------------------------------------------------ JTAG-to-AXI master
    wire [31:0] axil_awaddr, axil_wdata, axil_araddr, axil_rdata;
    wire [3:0]  axil_wstrb;
    wire [1:0]  axil_bresp, axil_rresp;
    wire        axil_awvalid, axil_awready, axil_wvalid, axil_wready, axil_bvalid, axil_bready;
    wire        axil_arvalid, axil_arready, axil_rvalid, axil_rready;

    jtag_axi_0 jtag_axi_i (
        .aclk(clk), .aresetn(!rst),
        .m_axi_awaddr(axil_awaddr), .m_axi_awprot(), .m_axi_awvalid(axil_awvalid),
        .m_axi_awready(axil_awready), .m_axi_wdata(axil_wdata), .m_axi_wstrb(axil_wstrb),
        .m_axi_wvalid(axil_wvalid), .m_axi_wready(axil_wready), .m_axi_bresp(axil_bresp),
        .m_axi_bvalid(axil_bvalid), .m_axi_bready(axil_bready), .m_axi_araddr(axil_araddr),
        .m_axi_arprot(), .m_axi_arvalid(axil_arvalid), .m_axi_arready(axil_arready),
        .m_axi_rdata(axil_rdata), .m_axi_rresp(axil_rresp), .m_axi_rvalid(axil_rvalid), .m_axi_rready(axil_rready)
    );

    // ------------------------------------------------------------------ SFP ports
    eth_sfp_ports #(.DATA_W(DATA_W), .EXAMPLE(DATA_W == 64 ? 32'h4531_3047 : 32'h4532_3547)) eth_i (
        .clk(clk), .rst(rst), .freerun_clk(clk), .freerun_rst(rst),
        .s_axil_awaddr(axil_awaddr), .s_axil_awvalid(axil_awvalid), .s_axil_awready(axil_awready),
        .s_axil_wdata(axil_wdata), .s_axil_wstrb(axil_wstrb), .s_axil_wvalid(axil_wvalid),
        .s_axil_wready(axil_wready), .s_axil_bresp(axil_bresp), .s_axil_bvalid(axil_bvalid),
        .s_axil_bready(axil_bready), .s_axil_araddr(axil_araddr), .s_axil_arvalid(axil_arvalid),
        .s_axil_arready(axil_arready), .s_axil_rdata(axil_rdata), .s_axil_rresp(axil_rresp),
        .s_axil_rvalid(axil_rvalid), .s_axil_rready(axil_rready),
        .sfp_refclk_p(sfp_refclk_p), .sfp_refclk_n(sfp_refclk_n),
        .sfp_rx_p(sfp_rx_p), .sfp_rx_n(sfp_rx_n), .sfp_tx_p(sfp_tx_p), .sfp_tx_n(sfp_tx_n),
        .sfp_mod_abs(sfp_mod_abs), .sfp_los(sfp_los), .sfp_tx_fault(sfp_tx_fault),
        .block_lock_out(sfp_led)
    );

    // ------------------------------------------------------------------ heartbeat
    logic [26:0] div = '0;
    always_ff @(posedge clk) begin
        div <= div + 1'b1;
    end
    assign led_hb = div[26];

endmodule

`default_nettype wire
