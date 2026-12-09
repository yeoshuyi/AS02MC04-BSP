// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R / 25GBASE-R PCS (IEEE 802.3 clauses 49 and 107, no FEC):
// XGMII-style parallel interface <-> 64b/66b <-> raw transceiver data.
//   DATA_W =  64: 10.3125 Gb/s with a 64-bit transceiver interface at 161.13 MHz
//   DATA_W = 128: 25.78125 Gb/s with a 128-bit transceiver interface at 201.42 MHz
//   TX: encoder per 64-bit lane group -> scrambler -> gearbox            (tx_clk)
//   RX: gearbox -> block lock, descrambler -> decoder per 64-bit group   (rx_clk)
// tx_ready is the clock enable for the XGMII source: it is low one cycle in 33 while the gearbox
// catches up. rx_valid qualifies xgmii_rxd/xgmii_rxc the same way. Until block lock is reached the
// received stream is all error characters.

`default_nettype none

module bsp_eth_pcs #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                  tx_clk,
    input  wire                  tx_rst,
    input  wire  [DATA_W-1:0]    xgmii_txd,
    input  wire  [DATA_W/8-1:0]  xgmii_txc,
    output logic                 tx_ready,
    output logic [DATA_W-1:0]    serdes_tx_data,

    input  wire                  rx_clk,
    input  wire                  rx_rst,
    input  wire  [DATA_W-1:0]    serdes_rx_data,
    output logic [DATA_W-1:0]    xgmii_rxd,
    output logic [DATA_W/8-1:0]  xgmii_rxc,
    output logic                 rx_valid,
    output logic                 rx_block_lock
);

    if (!(DATA_W inside {64, 128})) begin : g_bad_data_w
        $error("bsp_eth_pcs: DATA_W must be 64 or 128");
    end

    localparam int unsigned BLOCKS = DATA_W / 64;

    // ------------------------------------------------------------------ transmit
    logic [2*BLOCKS-1:0] enc_header, scr_header;
    logic [DATA_W-1:0]   enc_payload, scr_payload;

    for (genvar b = 0; b < BLOCKS; b++) begin : g_encoder
        bsp_baser_encoder encoder_i (
            .clk(tx_clk), .rst(tx_rst), .en(tx_ready),
            .xgmii_txd(xgmii_txd[64*b +: 64]), .xgmii_txc(xgmii_txc[8*b +: 8]),
            .tx_header(enc_header[2*b +: 2]), .tx_payload(enc_payload[64*b +: 64])
        );
    end

    bsp_baser_scrambler #(.DATA_W(DATA_W)) scrambler_i (
        .clk(tx_clk), .rst(tx_rst), .en(tx_ready),
        .in_header(enc_header), .in_payload(enc_payload),
        .out_header(scr_header), .out_payload(scr_payload)
    );

    bsp_baser_tx_gearbox #(.DATA_W(DATA_W)) tx_gearbox_i (
        .clk(tx_clk), .rst(tx_rst),
        .in_header(scr_header), .in_payload(scr_payload), .in_ready(tx_ready),
        .out_data(serdes_tx_data)
    );

    // ------------------------------------------------------------------ receive
    logic [2*BLOCKS-1:0] gb_header, dsc_header;
    logic [DATA_W-1:0]   gb_payload, dsc_payload;
    logic                gb_valid, dsc_valid, slip;

    bsp_baser_rx_gearbox #(.DATA_W(DATA_W)) rx_gearbox_i (
        .clk(rx_clk), .rst(rx_rst),
        .in_data(serdes_rx_data), .slip(slip),
        .out_header(gb_header), .out_payload(gb_payload), .out_valid(gb_valid)
    );

    bsp_baser_block_lock #(.BLOCKS(BLOCKS)) block_lock_i (
        .clk(rx_clk), .rst(rx_rst),
        .header(gb_header), .valid(gb_valid),
        .slip(slip), .locked(rx_block_lock)
    );

    bsp_baser_descrambler #(.DATA_W(DATA_W)) descrambler_i (
        .clk(rx_clk), .en(gb_valid),
        .in_header(rx_block_lock ? gb_header : '0), .in_payload(gb_payload),
        .out_header(dsc_header), .out_payload(dsc_payload)
    );

    for (genvar b = 0; b < BLOCKS; b++) begin : g_decoder
        bsp_baser_decoder decoder_i (
            .clk(rx_clk), .rst(rx_rst), .en(dsc_valid),
            .rx_header(dsc_header[2*b +: 2]), .rx_payload(dsc_payload[64*b +: 64]),
            .xgmii_rxd(xgmii_rxd[64*b +: 64]), .xgmii_rxc(xgmii_rxc[8*b +: 8])
        );
    end

    always_ff @(posedge rx_clk) begin
        dsc_valid <= gb_valid;
        rx_valid  <= dsc_valid;
        if (rx_rst) begin
            dsc_valid <= 1'b0;
            rx_valid  <= 1'b0;
        end
    end

endmodule

`default_nettype wire
