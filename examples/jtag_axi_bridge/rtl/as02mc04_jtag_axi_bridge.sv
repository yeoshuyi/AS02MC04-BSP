// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Minimal JTAG-to-AXI4 memory-mapped bridge: the AMD JTAG-to-AXI master (full AXI4, bursts)
// drives a 64 KiB block-RAM AXI4 slave (lib/rtl/bsp_axi4_ram.sv). Replace the RAM with your own
// AXI4 slave or interconnect to poke a design from the Vivado Tcl console or from scripts
// (scripts/tcl/as02mc04_axi.tcl). No PCIe, no transceivers: safe to load on any host or riser.

`default_nettype none

module as02mc04_jtag_axi_bridge (
    input  wire  clk_100m_p,
    input  wire  clk_100m_n,
    output logic led_hb
);

    wire clk_100m_ibuf, clk;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk));

    logic [15:0] por_sr = '1;
    always_ff @(posedge clk) begin
        por_sr <= {por_sr[14:0], 1'b0};
    end
    wire rst = por_sr[15];

    wire [0:0]  awid, bid, arid, rid;
    wire [31:0] awaddr, araddr, wdata, rdata;
    wire [7:0]  awlen, arlen;
    wire [2:0]  awsize, arsize, awprot_unused, arprot_unused;
    wire [1:0]  awburst, arburst, bresp, rresp;
    wire [3:0]  wstrb, awcache_unused, arcache_unused, awqos_unused, arqos_unused;
    wire        awlock_unused, arlock_unused;
    wire        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    wire        arvalid, arready, rlast, rvalid, rready;

    jtag_axi_full jtag_axi_i (
        .aclk(clk), .aresetn(!rst),
        .m_axi_awid(awid), .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize),
        .m_axi_awburst(awburst), .m_axi_awlock(awlock_unused), .m_axi_awcache(awcache_unused),
        .m_axi_awprot(awprot_unused), .m_axi_awqos(awqos_unused), .m_axi_awvalid(awvalid),
        .m_axi_awready(awready), .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(wlast),
        .m_axi_wvalid(wvalid), .m_axi_wready(wready), .m_axi_bid(bid), .m_axi_bresp(bresp),
        .m_axi_bvalid(bvalid), .m_axi_bready(bready), .m_axi_arid(arid), .m_axi_araddr(araddr),
        .m_axi_arlen(arlen), .m_axi_arsize(arsize), .m_axi_arburst(arburst), .m_axi_arlock(arlock_unused),
        .m_axi_arcache(arcache_unused), .m_axi_arprot(arprot_unused), .m_axi_arqos(arqos_unused),
        .m_axi_arvalid(arvalid), .m_axi_arready(arready), .m_axi_rid(rid), .m_axi_rdata(rdata),
        .m_axi_rresp(rresp), .m_axi_rlast(rlast), .m_axi_rvalid(rvalid), .m_axi_rready(rready)
    );

    bsp_axi4_ram #(.DATA_W(32), .ADDR_W(32), .ID_W(1), .BYTES(65536)) ram_i (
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

    logic [26:0] div = '0;
    always_ff @(posedge clk) begin
        div <= div + 1'b1;
    end
    assign led_hb = div[26];

    wire unused_ok = &{1'b0, awlock_unused, arlock_unused, awcache_unused, arcache_unused,
                       awprot_unused, arprot_unused, awqos_unused, arqos_unused};

endmodule

`default_nettype wire
