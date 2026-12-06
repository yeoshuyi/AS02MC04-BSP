// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Port-only stubs of AMD primitives and generated IP, used only for Verilator lint.
// Vivado uses the real cells; these files are never synthesised.

/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNDRIVEN */
`default_nettype none

module IBUFDS (input wire I, input wire IB, output wire O);
    assign O = I;
endmodule

module IBUF (input wire I, output wire O);
    assign O = I;
endmodule

module BUFG (input wire I, output wire O);
    assign O = I;
endmodule

module IBUFDS_GTE4 #(
    parameter logic [0:0] REFCLK_EN_TX_PATH  = 1'b0,
    parameter logic [1:0] REFCLK_HROW_CK_SEL = 2'b00,
    parameter logic [1:0] REFCLK_ICNTL_RX    = 2'b00
) (input wire I, input wire IB, input wire CEB, output wire O, output wire ODIV2);
    assign O = I;
    assign ODIV2 = I;
endmodule

module BUFG_GT (input wire I, input wire CE, input wire CEMASK, input wire CLR, input wire CLRMASK,
                input wire [2:0] DIV, output wire O);
    assign O = I;
endmodule

module USR_ACCESSE2 (output wire CFGCLK, output wire [31:0] DATA, output wire DATAVALID);
    assign CFGCLK = 1'b0;
    assign DATA = '0;
    assign DATAVALID = 1'b0;
endmodule

module SYSMONE4 #(
    parameter logic [15:0] INIT_40 = 16'h0, parameter logic [15:0] INIT_41 = 16'h0,
    parameter logic [15:0] INIT_42 = 16'h0, parameter logic [15:0] INIT_46 = 16'h0,
    parameter logic [15:0] INIT_48 = 16'h0,
    parameter int SYSMON_VUSER0_BANK = 0, parameter string SYSMON_VUSER0_MONITOR = "NONE",
    parameter int SYSMON_VUSER1_BANK = 0, parameter string SYSMON_VUSER1_MONITOR = "NONE",
    parameter int SYSMON_VUSER2_BANK = 0, parameter string SYSMON_VUSER2_MONITOR = "NONE",
    parameter int SYSMON_VUSER3_BANK = 0, parameter string SYSMON_VUSER3_MONITOR = "NONE"
) (
    output wire [15:0] ADC_DATA, output wire [15:0] ALM, output wire BUSY, output wire [5:0] CHANNEL,
    output wire [15:0] DO, output wire DRDY, output wire EOC, output wire EOS,
    output wire I2C_SCLK_TS, output wire I2C_SDA_TS, output wire JTAGBUSY, output wire JTAGLOCKED,
    output wire JTAGMODIFIED, output wire [4:0] MUXADDR, output wire OT, output wire SMBALERT_TS,
    input wire CONVST, input wire CONVSTCLK, input wire [7:0] DADDR, input wire DCLK, input wire DEN,
    input wire [15:0] DI, input wire DWE, input wire I2C_SCLK, input wire I2C_SDA, input wire RESET,
    input wire [15:0] VAUXN, input wire [15:0] VAUXP, input wire VN, input wire VP
);
endmodule

module jtag_axi_0 (
    input wire aclk, input wire aresetn,
    output wire [31:0] m_axi_awaddr, output wire [2:0] m_axi_awprot, output wire m_axi_awvalid,
    input wire m_axi_awready, output wire [31:0] m_axi_wdata, output wire [3:0] m_axi_wstrb,
    output wire m_axi_wvalid, input wire m_axi_wready, input wire [1:0] m_axi_bresp,
    input wire m_axi_bvalid, output wire m_axi_bready, output wire [31:0] m_axi_araddr,
    output wire [2:0] m_axi_arprot, output wire m_axi_arvalid, input wire m_axi_arready,
    input wire [31:0] m_axi_rdata, input wire [1:0] m_axi_rresp, input wire m_axi_rvalid,
    output wire m_axi_rready
);
endmodule

// Same ports as jtag_axi_0 (AXI4-Lite JTAG master), under the board_mgmt example's IP name.
module jtag_axi_lite (
    input wire aclk, input wire aresetn,
    output wire [31:0] m_axi_awaddr, output wire [2:0] m_axi_awprot, output wire m_axi_awvalid,
    input wire m_axi_awready, output wire [31:0] m_axi_wdata, output wire [3:0] m_axi_wstrb,
    output wire m_axi_wvalid, input wire m_axi_wready, input wire [1:0] m_axi_bresp,
    input wire m_axi_bvalid, output wire m_axi_bready, output wire [31:0] m_axi_araddr,
    output wire [2:0] m_axi_arprot, output wire m_axi_arvalid, input wire m_axi_arready,
    input wire [31:0] m_axi_rdata, input wire [1:0] m_axi_rresp, input wire m_axi_rvalid,
    output wire m_axi_rready
);
endmodule

module ibert_0 (
    output wire [3:0] txn_o, output wire [3:0] txp_o, input wire [3:0] rxn_i, input wire [3:0] rxp_i,
    input wire gtrefclk0_i, input wire gtrefclk1_i, input wire gtnorthrefclk0_i, input wire gtnorthrefclk1_i,
    input wire gtsouthrefclk0_i, input wire gtsouthrefclk1_i, input wire gtrefclk00_i, input wire gtrefclk10_i,
    input wire gtrefclk01_i, input wire gtrefclk11_i, input wire gtnorthrefclk00_i, input wire gtnorthrefclk10_i,
    input wire gtnorthrefclk01_i, input wire gtnorthrefclk11_i, input wire gtsouthrefclk00_i,
    input wire gtsouthrefclk10_i, input wire gtsouthrefclk01_i, input wire gtsouthrefclk11_i, input wire clk
);
endmodule

module jtag_axi_full (
    input wire aclk, input wire aresetn,
    output wire [0:0] m_axi_awid, output wire [31:0] m_axi_awaddr, output wire [7:0] m_axi_awlen,
    output wire [2:0] m_axi_awsize, output wire [1:0] m_axi_awburst, output wire m_axi_awlock,
    output wire [3:0] m_axi_awcache, output wire [2:0] m_axi_awprot, output wire [3:0] m_axi_awqos,
    output wire m_axi_awvalid, input wire m_axi_awready, output wire [31:0] m_axi_wdata,
    output wire [3:0] m_axi_wstrb, output wire m_axi_wlast, output wire m_axi_wvalid, input wire m_axi_wready,
    input wire [0:0] m_axi_bid, input wire [1:0] m_axi_bresp, input wire m_axi_bvalid, output wire m_axi_bready,
    output wire [0:0] m_axi_arid, output wire [31:0] m_axi_araddr, output wire [7:0] m_axi_arlen,
    output wire [2:0] m_axi_arsize, output wire [1:0] m_axi_arburst, output wire m_axi_arlock,
    output wire [3:0] m_axi_arcache, output wire [2:0] m_axi_arprot, output wire [3:0] m_axi_arqos,
    output wire m_axi_arvalid, input wire m_axi_arready, input wire [0:0] m_axi_rid,
    input wire [31:0] m_axi_rdata, input wire [1:0] m_axi_rresp, input wire m_axi_rlast,
    input wire m_axi_rvalid, output wire m_axi_rready
);
endmodule

module gt_sfp #(
    parameter int unsigned USER_W = 128   // both channels: 128 (10G) or 256 (25G)
) (
    input  wire [0:0]   gtwiz_userclk_tx_reset_in,
    output wire [0:0]   gtwiz_userclk_tx_srcclk_out, output wire [0:0] gtwiz_userclk_tx_usrclk_out,
    output wire [0:0]   gtwiz_userclk_tx_usrclk2_out, output wire [0:0] gtwiz_userclk_tx_active_out,
    input  wire [0:0]   gtwiz_userclk_rx_active_in,
    input  wire [0:0]   gtwiz_reset_clk_freerun_in, input wire [0:0] gtwiz_reset_all_in,
    input  wire [0:0]   gtwiz_reset_tx_pll_and_datapath_in, input wire [0:0] gtwiz_reset_tx_datapath_in,
    input  wire [0:0]   gtwiz_reset_rx_pll_and_datapath_in, input wire [0:0] gtwiz_reset_rx_datapath_in,
    output wire [0:0]   gtwiz_reset_rx_cdr_stable_out, output wire [0:0] gtwiz_reset_tx_done_out,
    output wire [0:0]   gtwiz_reset_rx_done_out,
    input  wire [USER_W-1:0] gtwiz_userdata_tx_in, output wire [USER_W-1:0] gtwiz_userdata_rx_out,
    input  wire [0:0]   gtrefclk00_in, output wire [0:0] qpll0lock_out,
    output wire [0:0]   qpll0outclk_out, output wire [0:0] qpll0outrefclk_out,
    input  wire [1:0]   gtyrxn_in, input wire [1:0] gtyrxp_in,
    input  wire [5:0]   loopback_in, input wire [1:0] rxpolarity_in, input wire [1:0] txpolarity_in,
    input  wire [1:0]   rxusrclk_in, input wire [1:0] rxusrclk2_in,
    output wire [1:0]   gtpowergood_out, output wire [1:0] gtytxn_out, output wire [1:0] gtytxp_out,
    output wire [1:0]   rxoutclk_out, output wire [1:0] rxpmaresetdone_out, output wire [1:0] rxprgdivresetdone_out,
    output wire [1:0]   txpmaresetdone_out, output wire [1:0] txprgdivresetdone_out
);
endmodule

module xdma_0 (
    input  wire sys_clk, input wire sys_clk_gt, input wire sys_rst_n, output wire user_lnk_up,
    output wire [7:0] pci_exp_txp, output wire [7:0] pci_exp_txn,
    input  wire [7:0] pci_exp_rxp, input wire [7:0] pci_exp_rxn,
    output wire axi_aclk, output wire axi_aresetn,
    input  wire [0:0] usr_irq_req, output wire [0:0] usr_irq_ack,
    output wire msi_enable, output wire [2:0] msi_vector_width,
    input  wire m_axi_awready, input wire m_axi_wready, input wire [3:0] m_axi_bid,
    input  wire [1:0] m_axi_bresp, input wire m_axi_bvalid, input wire m_axi_arready,
    input  wire [3:0] m_axi_rid, input wire [255:0] m_axi_rdata, input wire [1:0] m_axi_rresp,
    input  wire m_axi_rlast, input wire m_axi_rvalid,
    output wire [3:0] m_axi_awid, output wire [63:0] m_axi_awaddr, output wire [7:0] m_axi_awlen,
    output wire [2:0] m_axi_awsize, output wire [1:0] m_axi_awburst, output wire [2:0] m_axi_awprot,
    output wire m_axi_awvalid, output wire m_axi_awlock, output wire [3:0] m_axi_awcache,
    output wire [255:0] m_axi_wdata, output wire [31:0] m_axi_wstrb, output wire m_axi_wlast,
    output wire m_axi_wvalid, output wire m_axi_bready,
    output wire [3:0] m_axi_arid, output wire [63:0] m_axi_araddr, output wire [7:0] m_axi_arlen,
    output wire [2:0] m_axi_arsize, output wire [1:0] m_axi_arburst, output wire [2:0] m_axi_arprot,
    output wire m_axi_arvalid, output wire m_axi_arlock, output wire [3:0] m_axi_arcache,
    output wire m_axi_rready,
    output wire [31:0] m_axil_awaddr, output wire [2:0] m_axil_awprot, output wire m_axil_awvalid,
    input  wire m_axil_awready, output wire [31:0] m_axil_wdata, output wire [3:0] m_axil_wstrb,
    output wire m_axil_wvalid, input wire m_axil_wready, input wire m_axil_bvalid,
    input  wire [1:0] m_axil_bresp, output wire m_axil_bready, output wire [31:0] m_axil_araddr,
    output wire [2:0] m_axil_arprot, output wire m_axil_arvalid, input wire m_axil_arready,
    input  wire [31:0] m_axil_rdata, input wire [1:0] m_axil_rresp, input wire m_axil_rvalid,
    output wire m_axil_rready
);
endmodule

`default_nettype wire
/* verilator lint_on UNDRIVEN */
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on UNUSEDSIGNAL */
