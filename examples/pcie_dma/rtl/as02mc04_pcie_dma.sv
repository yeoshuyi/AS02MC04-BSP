// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// PCIe Gen3 x8 DMA endpoint for the AS02MC04 (AMD XDMA, vendor/device 10EE:9038), with 10G Ethernet
// test ports on both SFP cages.
// * DMA (H2C/C2H channel 0) -> AXI4, 256-bit at 250 MHz -> 512 KiB of UltraRAM (bsp_axi4_ram).
//   The host reads and writes card addresses 0x0..0x7FFFF; higher addresses wrap.
// * BAR 0 (AXI4-Lite) -> bsp_axil_demux, 4 KiB windows:
//     0x0000  pcie_dma_regs  ID, scratch, LEDs, link status, cycle counter
//     0x1000  bsp_axil_drp   SYSMONE4 (temperature, supplies)
//     0x2000  eth_sfp_ports  10GBASE-R test ports on both SFP cages (examples/eth_sfp, same register map)
// * led[0] shows link up, sfp_led shows Ethernet block lock per cage, led_hb blinks from the 100 MHz system clock whether or not a host is present.
// The board routes PCIe lane 0 to GTY X0Y7; the IP configuration (ip/xdma_0.tcl) handles the lane order.

`default_nettype none

module as02mc04_pcie_dma (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,

    input  wire        pcie_refclk_p,
    input  wire        pcie_refclk_n,
    input  wire        pcie_perst_n,
    output wire  [7:0] pcie_tx_p,
    output wire  [7:0] pcie_tx_n,
    input  wire  [7:0] pcie_rx_p,
    input  wire  [7:0] pcie_rx_n,

    input  wire        sfp_refclk_p,
    input  wire        sfp_refclk_n,
    input  wire  [1:0] sfp_rx_p,
    input  wire  [1:0] sfp_rx_n,
    output logic [1:0] sfp_tx_p,
    output logic [1:0] sfp_tx_n,
    input  wire  [1:0] sfp_mod_abs,
    input  wire  [1:0] sfp_los,
    input  wire  [1:0] sfp_tx_fault,

    output logic [3:0] led,
    output logic [1:0] sfp_led,
    output logic       led_hb
);

    // ------------------------------------------------------------------ clocks and reset
    wire clk_100m_ibuf, clk_100m;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk_100m));

    // Power-on reset for the logic on the system clock (the Ethernet transceiver reset sequencer).
    logic [15:0] por_sr = '1;
    always_ff @(posedge clk_100m) begin
        por_sr <= {por_sr[14:0], 1'b0};
    end
    wire rst_100m = por_sr[15];

    // PCIe reference clock: O feeds the transceivers, ODIV2 (also 100 MHz here) the core logic.
    // The XDMA core buffers ODIV2 with its own BUFG_GT, so it is connected directly.
    wire refclk_gt, refclk;
    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) ibufds_pcie (
        .I(pcie_refclk_p), .IB(pcie_refclk_n), .CEB(1'b0), .O(refclk_gt), .ODIV2(refclk)
    );

    wire perst_n;
    IBUF ibuf_perst (.I(pcie_perst_n), .O(perst_n));

    // ------------------------------------------------------------------ XDMA
    wire        clk, rst_n, link_up, msi_enable;
    wire [3:0]  awid, bid, arid, rid;
    wire [63:0] awaddr, araddr;
    wire [7:0]  awlen, arlen;
    wire [2:0]  awsize, arsize;
    wire [1:0]  awburst, arburst, bresp, rresp;
    wire [255:0] wdata, rdata;
    wire [31:0] wstrb;
    wire        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    wire        arvalid, arready, rlast, rvalid, rready;

    wire [31:0] l_awaddr, l_wdata, l_araddr, l_rdata;
    wire [3:0]  l_wstrb;
    wire [1:0]  l_bresp, l_rresp;
    wire        l_awvalid, l_awready, l_wvalid, l_wready, l_bvalid, l_bready;
    wire        l_arvalid, l_arready, l_rvalid, l_rready;

    xdma_0 xdma_i (
        .sys_clk(refclk), .sys_clk_gt(refclk_gt), .sys_rst_n(perst_n), .user_lnk_up(link_up),
        .pci_exp_txp(pcie_tx_p), .pci_exp_txn(pcie_tx_n), .pci_exp_rxp(pcie_rx_p), .pci_exp_rxn(pcie_rx_n),
        .axi_aclk(clk), .axi_aresetn(rst_n),
        .usr_irq_req(1'b0), .usr_irq_ack(), .msi_enable(msi_enable), .msi_vector_width(),
        .m_axi_awid(awid), .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize),
        .m_axi_awburst(awburst), .m_axi_awprot(), .m_axi_awvalid(awvalid), .m_axi_awlock(),
        .m_axi_awcache(), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(wlast), .m_axi_wvalid(wvalid),
        .m_axi_wready(wready),
        .m_axi_bid(bid), .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_arid(arid), .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(arsize),
        .m_axi_arburst(arburst), .m_axi_arprot(), .m_axi_arvalid(arvalid), .m_axi_arlock(),
        .m_axi_arcache(), .m_axi_arready(arready),
        .m_axi_rid(rid), .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rlast(rlast),
        .m_axi_rvalid(rvalid), .m_axi_rready(rready),
        .m_axil_awaddr(l_awaddr), .m_axil_awprot(), .m_axil_awvalid(l_awvalid), .m_axil_awready(l_awready),
        .m_axil_wdata(l_wdata), .m_axil_wstrb(l_wstrb), .m_axil_wvalid(l_wvalid), .m_axil_wready(l_wready),
        .m_axil_bvalid(l_bvalid), .m_axil_bresp(l_bresp), .m_axil_bready(l_bready),
        .m_axil_araddr(l_araddr), .m_axil_arprot(), .m_axil_arvalid(l_arvalid), .m_axil_arready(l_arready),
        .m_axil_rdata(l_rdata), .m_axil_rresp(l_rresp), .m_axil_rvalid(l_rvalid), .m_axil_rready(l_rready)
    );

    wire rst = !rst_n;

    // ------------------------------------------------------------------ DMA target memory
    bsp_axi4_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .BYTES(512 * 1024), .RAM_STYLE("ultra")) ram_i (
        .clk(clk), .rst(rst),
        .s_axi_awid(awid), .s_axi_awaddr(awaddr), .s_axi_awlen(awlen), .s_axi_awsize(awsize),
        .s_axi_awburst(awburst), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wlast(wlast), .s_axi_wvalid(wvalid),
        .s_axi_wready(wready), .s_axi_bid(bid), .s_axi_bresp(bresp), .s_axi_bvalid(bvalid),
        .s_axi_bready(bready), .s_axi_arid(arid), .s_axi_araddr(araddr), .s_axi_arlen(arlen),
        .s_axi_arsize(arsize), .s_axi_arburst(arburst), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rid(rid), .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast),
        .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    // ------------------------------------------------------------------ BAR 0 peripherals
    localparam int unsigned SLAVES = 3;

    wire [SLAVES*12-1:0] p_awaddr, p_araddr;
    wire [SLAVES*32-1:0] p_wdata, p_rdata;
    wire [SLAVES*4-1:0]  p_wstrb;
    wire [SLAVES*2-1:0]  p_bresp, p_rresp;
    wire [SLAVES-1:0]    p_awvalid, p_awready, p_wvalid, p_wready, p_bvalid, p_bready;
    wire [SLAVES-1:0]    p_arvalid, p_arready, p_rvalid, p_rready;

    bsp_axil_demux #(.SLAVES(SLAVES), .ADDR_W(32), .WINDOW_W(12)) demux_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(l_awaddr), .s_axil_awvalid(l_awvalid), .s_axil_awready(l_awready),
        .s_axil_wdata(l_wdata), .s_axil_wstrb(l_wstrb), .s_axil_wvalid(l_wvalid), .s_axil_wready(l_wready),
        .s_axil_bresp(l_bresp), .s_axil_bvalid(l_bvalid), .s_axil_bready(l_bready),
        .s_axil_araddr(l_araddr), .s_axil_arvalid(l_arvalid), .s_axil_arready(l_arready),
        .s_axil_rdata(l_rdata), .s_axil_rresp(l_rresp), .s_axil_rvalid(l_rvalid), .s_axil_rready(l_rready),
        .m_axil_awaddr(p_awaddr), .m_axil_awvalid(p_awvalid), .m_axil_awready(p_awready),
        .m_axil_wdata(p_wdata), .m_axil_wstrb(p_wstrb), .m_axil_wvalid(p_wvalid), .m_axil_wready(p_wready),
        .m_axil_bresp(p_bresp), .m_axil_bvalid(p_bvalid), .m_axil_bready(p_bready),
        .m_axil_araddr(p_araddr), .m_axil_arvalid(p_arvalid), .m_axil_arready(p_arready),
        .m_axil_rdata(p_rdata), .m_axil_rresp(p_rresp), .m_axil_rvalid(p_rvalid), .m_axil_rready(p_rready)
    );

    logic [3:0] led_reg;

    pcie_dma_regs regs_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(p_awaddr[11:0]), .s_axil_awvalid(p_awvalid[0]), .s_axil_awready(p_awready[0]),
        .s_axil_wdata(p_wdata[31:0]), .s_axil_wstrb(p_wstrb[3:0]), .s_axil_wvalid(p_wvalid[0]),
        .s_axil_wready(p_wready[0]), .s_axil_bresp(p_bresp[1:0]), .s_axil_bvalid(p_bvalid[0]),
        .s_axil_bready(p_bready[0]), .s_axil_araddr(p_araddr[11:0]), .s_axil_arvalid(p_arvalid[0]),
        .s_axil_arready(p_arready[0]), .s_axil_rdata(p_rdata[31:0]), .s_axil_rresp(p_rresp[1:0]),
        .s_axil_rvalid(p_rvalid[0]), .s_axil_rready(p_rready[0]),
        .led(led_reg), .status({msi_enable, link_up})
    );

    wire        drp_en, drp_we, drp_rdy;
    wire [7:0]  drp_addr;
    wire [15:0] drp_di, drp_do;

    bsp_axil_drp #(.DRP_ADDR_W(8), .ADDR_W(12)) drp_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(p_awaddr[23:12]), .s_axil_awvalid(p_awvalid[1]), .s_axil_awready(p_awready[1]),
        .s_axil_wdata(p_wdata[63:32]), .s_axil_wstrb(p_wstrb[7:4]), .s_axil_wvalid(p_wvalid[1]),
        .s_axil_wready(p_wready[1]), .s_axil_bresp(p_bresp[3:2]), .s_axil_bvalid(p_bvalid[1]),
        .s_axil_bready(p_bready[1]), .s_axil_araddr(p_araddr[23:12]), .s_axil_arvalid(p_arvalid[1]),
        .s_axil_arready(p_arready[1]), .s_axil_rdata(p_rdata[63:32]), .s_axil_rresp(p_rresp[3:2]),
        .s_axil_rvalid(p_rvalid[1]), .s_axil_rready(p_rready[1]),
        .drp_en(drp_en), .drp_we(drp_we), .drp_addr(drp_addr), .drp_di(drp_di), .drp_do(drp_do),
        .drp_rdy(drp_rdy)
    );

    // The Ethernet registers run on the PCIe user clock; the transceiver resets on the system clock,
    // which keeps running while the PCIe link is down.
    eth_sfp_ports #(.DATA_W(64)) eth_i (
        .clk(clk), .rst(rst), .freerun_clk(clk_100m), .freerun_rst(rst_100m),
        .s_axil_awaddr({20'd0, p_awaddr[35:24]}), .s_axil_awvalid(p_awvalid[2]), .s_axil_awready(p_awready[2]),
        .s_axil_wdata(p_wdata[95:64]), .s_axil_wstrb(p_wstrb[11:8]), .s_axil_wvalid(p_wvalid[2]),
        .s_axil_wready(p_wready[2]), .s_axil_bresp(p_bresp[5:4]), .s_axil_bvalid(p_bvalid[2]),
        .s_axil_bready(p_bready[2]), .s_axil_araddr({20'd0, p_araddr[35:24]}), .s_axil_arvalid(p_arvalid[2]),
        .s_axil_arready(p_arready[2]), .s_axil_rdata(p_rdata[95:64]), .s_axil_rresp(p_rresp[5:4]),
        .s_axil_rvalid(p_rvalid[2]), .s_axil_rready(p_rready[2]),
        .sfp_refclk_p(sfp_refclk_p), .sfp_refclk_n(sfp_refclk_n),
        .sfp_rx_p(sfp_rx_p), .sfp_rx_n(sfp_rx_n), .sfp_tx_p(sfp_tx_p), .sfp_tx_n(sfp_tx_n),
        .sfp_mod_abs(sfp_mod_abs), .sfp_los(sfp_los), .sfp_tx_fault(sfp_tx_fault),
        .block_lock_out(sfp_led)
    );

    // Continuous sequence of calibration, temperature, VCCINT, VCCAUX and VCCBRAM (UG580).
    // INIT_42 divides the 250 MHz DCLK by 50: the ADC clock must stay at or below 5.2 MHz.
    SYSMONE4 #(
        .INIT_41(16'h2000),
        .INIT_42(16'h3200),
        .INIT_46(16'h0000),
        .INIT_48(16'h4701),
        .SYSMON_VUSER0_BANK(0), .SYSMON_VUSER0_MONITOR("NONE"),
        .SYSMON_VUSER1_BANK(0), .SYSMON_VUSER1_MONITOR("NONE"),
        .SYSMON_VUSER2_BANK(0), .SYSMON_VUSER2_MONITOR("NONE"),
        .SYSMON_VUSER3_BANK(0), .SYSMON_VUSER3_MONITOR("NONE")
    ) sysmon_i (
        .DCLK(clk), .DEN(drp_en), .DWE(drp_we), .DADDR(drp_addr), .DI(drp_di), .DO(drp_do),
        .DRDY(drp_rdy), .RESET(rst), .CONVST(1'b0), .CONVSTCLK(1'b0),
        .VP(1'b0), .VN(1'b0), .VAUXP(16'h0000), .VAUXN(16'h0000),
        .I2C_SCLK(1'b0), .I2C_SDA(1'b0), .I2C_SCLK_TS(), .I2C_SDA_TS(),
        .SMBALERT_TS(), .ALM(), .OT(),
        .ADC_DATA(), .CHANNEL(), .MUXADDR(),
        .EOC(), .EOS(), .BUSY(),
        .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED()
    );

    // ------------------------------------------------------------------ LEDs
    logic [26:0] div = '0;
    always_ff @(posedge clk_100m) begin
        div <= div + 1'b1;
    end
    assign led_hb = div[26];
    assign led    = {led_reg[3:1], led_reg[0] | link_up};

endmodule

`default_nettype wire
