// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Board management example for the AS02MC04, all reached over JTAG from Vivado:
// * AXI4 master (jtag_axi_full)  -> 512 KiB of UltraRAM (bsp_axi4_ram), on-chip memory in place of
//   the DRAM this board does not have
// * AXI4-Lite master (jtag_axi_lite) -> bsp_axil_demux, 4 KiB windows:
//     0x0000  board_mgmt_regs      ID, scratch, LEDs, SFP sideband status
//     0x1000  bsp_axil_i2c_reader  read-only I2C: bus 0 local I2C (FRU EEPROM), 1 PCIe-edge SMBus,
//                                  2 SFP0 module, 3 SFP1 module
//     0x2000  bsp_axil_drp         SYSMONE4 registers (temperature and supply voltages)

`default_nettype none

module as02mc04_board_mgmt (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,

    output logic [3:0] led,
    output logic       led_r,
    output logic       led_g,
    output logic       led_hb,
    output logic [1:0] sfp_led,

    inout  wire        i2c_scl,
    inout  wire        i2c_sda,
    inout  wire        smb_scl,
    inout  wire        smb_sda,
    inout  wire  [1:0] sfp_scl,
    inout  wire  [1:0] sfp_sda,

    input  wire  [1:0] sfp_mod_abs,
    input  wire  [1:0] sfp_los,
    input  wire  [1:0] sfp_tx_fault
);

    // ------------------------------------------------------------------ clock and reset
    wire clk_100m_ibuf, clk;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk));

    logic [15:0] por_sr = '1;
    always_ff @(posedge clk) begin
        por_sr <= {por_sr[14:0], 1'b0};
    end
    wire rst = por_sr[15];

    // ------------------------------------------------------------------ AXI4: on-chip memory
    wire [0:0]  awid, bid, arid, rid;
    wire [31:0] awaddr, araddr, wdata, rdata;
    wire [7:0]  awlen, arlen;
    wire [2:0]  awsize, arsize;
    wire [1:0]  awburst, arburst, bresp, rresp;
    wire [3:0]  wstrb;
    wire        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    wire        arvalid, arready, rlast, rvalid, rready;

    jtag_axi_full jtag_axi_full_i (
        .aclk(clk), .aresetn(!rst),
        .m_axi_awid(awid), .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize),
        .m_axi_awburst(awburst), .m_axi_awlock(), .m_axi_awcache(),
        .m_axi_awprot(), .m_axi_awqos(), .m_axi_awvalid(awvalid),
        .m_axi_awready(awready), .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(wlast),
        .m_axi_wvalid(wvalid), .m_axi_wready(wready), .m_axi_bid(bid), .m_axi_bresp(bresp),
        .m_axi_bvalid(bvalid), .m_axi_bready(bready), .m_axi_arid(arid), .m_axi_araddr(araddr),
        .m_axi_arlen(arlen), .m_axi_arsize(arsize), .m_axi_arburst(arburst), .m_axi_arlock(),
        .m_axi_arcache(), .m_axi_arprot(), .m_axi_arqos(),
        .m_axi_arvalid(arvalid), .m_axi_arready(arready), .m_axi_rid(rid), .m_axi_rdata(rdata),
        .m_axi_rresp(rresp), .m_axi_rlast(rlast), .m_axi_rvalid(rvalid), .m_axi_rready(rready)
    );

    bsp_axi4_ram #(.DATA_W(32), .ADDR_W(32), .ID_W(1), .BYTES(512 * 1024), .RAM_STYLE("ultra")) ram_i (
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

    // ------------------------------------------------------------------ AXI4-Lite: peripherals
    localparam int unsigned SLAVES = 3;

    wire [31:0] l_awaddr, l_wdata, l_araddr, l_rdata;
    wire [3:0]  l_wstrb;
    wire [1:0]  l_bresp, l_rresp;
    wire        l_awvalid, l_awready, l_wvalid, l_wready, l_bvalid, l_bready;
    wire        l_arvalid, l_arready, l_rvalid, l_rready;

    jtag_axi_lite jtag_axi_lite_i (
        .aclk(clk), .aresetn(!rst),
        .m_axi_awaddr(l_awaddr), .m_axi_awprot(), .m_axi_awvalid(l_awvalid), .m_axi_awready(l_awready),
        .m_axi_wdata(l_wdata), .m_axi_wstrb(l_wstrb), .m_axi_wvalid(l_wvalid), .m_axi_wready(l_wready),
        .m_axi_bresp(l_bresp), .m_axi_bvalid(l_bvalid), .m_axi_bready(l_bready),
        .m_axi_araddr(l_araddr), .m_axi_arprot(), .m_axi_arvalid(l_arvalid), .m_axi_arready(l_arready),
        .m_axi_rdata(l_rdata), .m_axi_rresp(l_rresp), .m_axi_rvalid(l_rvalid), .m_axi_rready(l_rready)
    );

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

    // Window 0: registers
    logic [5:0] led_reg;
    wire  [5:0] sfp_status;

    board_mgmt_regs regs_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(p_awaddr[11:0]), .s_axil_awvalid(p_awvalid[0]), .s_axil_awready(p_awready[0]),
        .s_axil_wdata(p_wdata[31:0]), .s_axil_wstrb(p_wstrb[3:0]), .s_axil_wvalid(p_wvalid[0]),
        .s_axil_wready(p_wready[0]), .s_axil_bresp(p_bresp[1:0]), .s_axil_bvalid(p_bvalid[0]),
        .s_axil_bready(p_bready[0]), .s_axil_araddr(p_araddr[11:0]), .s_axil_arvalid(p_arvalid[0]),
        .s_axil_arready(p_arready[0]), .s_axil_rdata(p_rdata[31:0]), .s_axil_rresp(p_rresp[1:0]),
        .s_axil_rvalid(p_rvalid[0]), .s_axil_rready(p_rready[0]),
        .led(led_reg), .sfp_status(sfp_status)
    );

    // The sideband inputs are slow, asynchronous levels.
    wire [5:0] sfp_sideband = {sfp_tx_fault, sfp_los, sfp_mod_abs};
    for (genvar i = 0; i < 6; i++) begin : g_sfp_sync
        bsp_sync_bit sync_i (.clk(clk), .d(sfp_sideband[i]), .q(sfp_status[i]));
    end

    // Window 1: I2C, open-drain pins
    wire [3:0] scl_in, sda_in, scl_low, sda_low;

    bsp_axil_i2c_reader #(.BUSES(4), .CLK_HZ(100_000_000), .I2C_HZ(100_000)) i2c_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(p_awaddr[23:12]), .s_axil_awvalid(p_awvalid[1]), .s_axil_awready(p_awready[1]),
        .s_axil_wdata(p_wdata[63:32]), .s_axil_wstrb(p_wstrb[7:4]), .s_axil_wvalid(p_wvalid[1]),
        .s_axil_wready(p_wready[1]), .s_axil_bresp(p_bresp[3:2]), .s_axil_bvalid(p_bvalid[1]),
        .s_axil_bready(p_bready[1]), .s_axil_araddr(p_araddr[23:12]), .s_axil_arvalid(p_arvalid[1]),
        .s_axil_arready(p_arready[1]), .s_axil_rdata(p_rdata[63:32]), .s_axil_rresp(p_rresp[3:2]),
        .s_axil_rvalid(p_rvalid[1]), .s_axil_rready(p_rready[1]),
        .scl_i(scl_in), .sda_i(sda_in), .scl_drive_low(scl_low), .sda_drive_low(sda_low)
    );

    assign i2c_scl    = scl_low[0] ? 1'b0 : 1'bz;
    assign i2c_sda    = sda_low[0] ? 1'b0 : 1'bz;
    assign smb_scl    = scl_low[1] ? 1'b0 : 1'bz;
    assign smb_sda    = sda_low[1] ? 1'b0 : 1'bz;
    assign sfp_scl[0] = scl_low[2] ? 1'b0 : 1'bz;
    assign sfp_sda[0] = sda_low[2] ? 1'b0 : 1'bz;
    assign sfp_scl[1] = scl_low[3] ? 1'b0 : 1'bz;
    assign sfp_sda[1] = sda_low[3] ? 1'b0 : 1'bz;
    assign scl_in     = {sfp_scl[1], sfp_scl[0], smb_scl, i2c_scl};
    assign sda_in     = {sfp_sda[1], sfp_sda[0], smb_sda, i2c_sda};

    // Window 2: SYSMON
    wire        drp_en, drp_we, drp_rdy;
    wire [7:0]  drp_addr;
    wire [15:0] drp_di, drp_do;

    bsp_axil_drp #(.DRP_ADDR_W(8), .ADDR_W(12)) drp_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(p_awaddr[35:24]), .s_axil_awvalid(p_awvalid[2]), .s_axil_awready(p_awready[2]),
        .s_axil_wdata(p_wdata[95:64]), .s_axil_wstrb(p_wstrb[11:8]), .s_axil_wvalid(p_wvalid[2]),
        .s_axil_wready(p_wready[2]), .s_axil_bresp(p_bresp[5:4]), .s_axil_bvalid(p_bvalid[2]),
        .s_axil_bready(p_bready[2]), .s_axil_araddr(p_araddr[35:24]), .s_axil_arvalid(p_arvalid[2]),
        .s_axil_arready(p_arready[2]), .s_axil_rdata(p_rdata[95:64]), .s_axil_rresp(p_rresp[5:4]),
        .s_axil_rvalid(p_rvalid[2]), .s_axil_rready(p_rready[2]),
        .drp_en(drp_en), .drp_we(drp_we), .drp_addr(drp_addr), .drp_di(drp_di), .drp_do(drp_do),
        .drp_rdy(drp_rdy)
    );

    // Continuous sequence (INIT_41), DCLK/32 ADC clock (INIT_42), VUSER0..1 = VCCO of banks 86/87
    // (INIT_46), calibration, temperature, VCCINT, VCCAUX and VCCBRAM (INIT_48).
    SYSMONE4 #(
        .INIT_41(16'h2000),
        .INIT_42(16'h2000),
        .INIT_46(16'h0003),
        .INIT_48(16'h4701),
        .SYSMON_VUSER0_BANK(86), .SYSMON_VUSER0_MONITOR("VCCO"),
        .SYSMON_VUSER1_BANK(87), .SYSMON_VUSER1_MONITOR("VCCO"),
        .SYSMON_VUSER2_BANK(0),  .SYSMON_VUSER2_MONITOR("NONE"),
        .SYSMON_VUSER3_BANK(0),  .SYSMON_VUSER3_MONITOR("NONE")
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
    always_ff @(posedge clk) begin
        div <= div + 1'b1;
    end

    assign led     = led_reg[3:0];
    assign led_r   = led_reg[4];
    assign led_g   = led_reg[5];
    assign led_hb  = div[26];
    assign sfp_led = '0;

endmodule

`default_nettype wire
