// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// BASE-R Ethernet MAC + PCS: AXI4-Stream frames <-> raw transceiver data.
//   DATA_W =  64: 10GBASE-R, GTY raw 64-bit at 10.3125 Gb/s, tx/rx clocks 161.13 MHz
//   DATA_W = 128: 25GBASE-R, GTY raw 128-bit at 25.78125 Gb/s, tx/rx clocks 201.42 MHz
// See bsp_eth_mac_tx, bsp_eth_mac_rx and bsp_eth_pcs for details.

`default_nettype none

module bsp_eth_mac_pcs #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                  tx_clk,
    input  wire                  tx_rst,
    input  wire  [DATA_W-1:0]    s_axis_tx_tdata,
    input  wire  [DATA_W/8-1:0]  s_axis_tx_tkeep,
    input  wire                  s_axis_tx_tvalid,
    output logic                 s_axis_tx_tready,
    input  wire                  s_axis_tx_tlast,
    input  wire                  s_axis_tx_tuser,
    output logic [DATA_W-1:0]    serdes_tx_data,

    input  wire                  rx_clk,
    input  wire                  rx_rst,
    input  wire  [DATA_W-1:0]    serdes_rx_data,
    output logic [DATA_W-1:0]    m_axis_rx_tdata,
    output logic [DATA_W/8-1:0]  m_axis_rx_tkeep,
    output logic                 m_axis_rx_tvalid,
    output logic                 m_axis_rx_tlast,
    output logic                 m_axis_rx_tuser,
    output logic                 rx_block_lock
);

    logic [DATA_W-1:0]   xgmii_txd, xgmii_rxd;
    logic [DATA_W/8-1:0] xgmii_txc, xgmii_rxc;
    logic                tx_ready, rx_valid;

    bsp_eth_mac_tx #(.DATA_W(DATA_W)) mac_tx_i (
        .clk(tx_clk), .rst(tx_rst), .clk_en(tx_ready),
        .s_axis_tdata(s_axis_tx_tdata), .s_axis_tkeep(s_axis_tx_tkeep), .s_axis_tvalid(s_axis_tx_tvalid),
        .s_axis_tready(s_axis_tx_tready), .s_axis_tlast(s_axis_tx_tlast), .s_axis_tuser(s_axis_tx_tuser),
        .xgmii_txd(xgmii_txd), .xgmii_txc(xgmii_txc)
    );

    bsp_eth_pcs #(.DATA_W(DATA_W)) pcs_i (
        .tx_clk(tx_clk), .tx_rst(tx_rst), .xgmii_txd(xgmii_txd), .xgmii_txc(xgmii_txc),
        .tx_ready(tx_ready), .serdes_tx_data(serdes_tx_data),
        .rx_clk(rx_clk), .rx_rst(rx_rst), .serdes_rx_data(serdes_rx_data),
        .xgmii_rxd(xgmii_rxd), .xgmii_rxc(xgmii_rxc), .rx_valid(rx_valid), .rx_block_lock(rx_block_lock)
    );

    bsp_eth_mac_rx #(.DATA_W(DATA_W)) mac_rx_i (
        .clk(rx_clk), .rst(rx_rst), .clk_en(rx_valid),
        .xgmii_rxd(xgmii_rxd), .xgmii_rxc(xgmii_rxc),
        .m_axis_tdata(m_axis_rx_tdata), .m_axis_tkeep(m_axis_rx_tkeep), .m_axis_tvalid(m_axis_rx_tvalid),
        .m_axis_tlast(m_axis_rx_tlast), .m_axis_tuser(m_axis_rx_tuser)
    );

endmodule

`default_nettype wire
