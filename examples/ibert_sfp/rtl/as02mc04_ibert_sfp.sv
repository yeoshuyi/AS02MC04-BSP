// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// IBERT (AMD integrated bit-error-ratio tester) on GTY quad 227, which carries both SFP28 cages.
//   channel 3 (GTYE4_CHANNEL_X0Y15) = SFP0, channel 2 (X0Y14) = SFP1,
//   channels 0/1 have no SFP cage (pins F7/E5 TX, D2/C4 RX); the core drives them anyway.
// QPLL0 runs from the 156.25 MHz SFP reference clock (MGTREFCLK0_227). The line rate is fixed at
// build time (see ip/ibert_0.tcl); loopback, PRBS pattern and BER counting are controlled over JTAG
// (tests/ibert.tcl). led_hb blinks so a configured board is visible.

`default_nettype none

module as02mc04_ibert_sfp (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,
    input  wire        sfp_refclk_p,
    input  wire        sfp_refclk_n,
    input  wire  [3:0] gt_rx_p,
    input  wire  [3:0] gt_rx_n,
    output wire  [3:0] gt_tx_p,
    output wire  [3:0] gt_tx_n,
    output logic       led_hb
);

    wire clk_100m_ibuf, clk;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk));

    wire sfp_refclk, sfp_refclk_odiv2_unused;
    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) ibufds_sfp_ref (
        .I(sfp_refclk_p), .IB(sfp_refclk_n), .CEB(1'b0), .O(sfp_refclk), .ODIV2(sfp_refclk_odiv2_unused)
    );

    ibert_0 ibert_i (
        .txn_o(gt_tx_n), .txp_o(gt_tx_p), .rxn_i(gt_rx_n), .rxp_i(gt_rx_p),
        .gtrefclk0_i(1'b0), .gtrefclk1_i(1'b0),
        .gtnorthrefclk0_i(1'b0), .gtnorthrefclk1_i(1'b0), .gtsouthrefclk0_i(1'b0), .gtsouthrefclk1_i(1'b0),
        .gtrefclk00_i(sfp_refclk), .gtrefclk10_i(1'b0), .gtrefclk01_i(1'b0), .gtrefclk11_i(1'b0),
        .gtnorthrefclk00_i(1'b0), .gtnorthrefclk10_i(1'b0), .gtnorthrefclk01_i(1'b0), .gtnorthrefclk11_i(1'b0),
        .gtsouthrefclk00_i(1'b0), .gtsouthrefclk10_i(1'b0), .gtsouthrefclk01_i(1'b0), .gtsouthrefclk11_i(1'b0),
        .clk(clk)
    );

    logic [26:0] div = '0;
    always_ff @(posedge clk) begin
        div <= div + 1'b1;
    end
    assign led_hb = div[26];

    wire unused_ok = &{1'b0, sfp_refclk_odiv2_unused};

endmodule

`default_nettype wire
