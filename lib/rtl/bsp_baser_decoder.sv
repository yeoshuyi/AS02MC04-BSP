// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R 64b/66b decoder (IEEE 802.3 clause 49.2.11): one 66-bit block per enabled cycle to one
// 64-bit XGMII word, registered. Decodes data, all-control, start (lane 0/4) and terminate blocks;
// an invalid sync header, an unknown block type or an ordered set decodes to eight error characters.

`default_nettype none

module bsp_baser_decoder (
    input  wire         clk,
    input  wire         rst,
    input  wire         en,

    input  wire  [1:0]  rx_header,
    input  wire  [63:0] rx_payload,

    output logic [63:0] xgmii_rxd,
    output logic [7:0]  xgmii_rxc
);

    localparam logic [1:0] SYNC_DATA = 2'b10;
    localparam logic [1:0] SYNC_CTRL = 2'b01;

    localparam logic [7:0] XGMII_IDLE  = 8'h07;
    localparam logic [7:0] XGMII_START = 8'hFB;
    localparam logic [7:0] XGMII_TERM  = 8'hFD;
    localparam logic [7:0] XGMII_ERROR = 8'hFE;
    localparam logic [6:0] CODE_IDLE   = 7'h00;

    localparam logic [7:0] BT_CTRL    = 8'h1E;
    localparam logic [7:0] BT_START_4 = 8'h33;
    localparam logic [7:0] BT_START_0 = 8'h78;
    localparam logic [7:0] BT_TERM [8] = '{8'h87, 8'h99, 8'hAA, 8'hB4, 8'hCC, 8'hD2, 8'hE1, 8'hFF};

    // XGMII characters for the 7-bit control code of every lane position.
    logic [63:0] ctrl_chars;
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            ctrl_chars[8*i +: 8] = rx_payload[8 + 7*i +: 7] == CODE_IDLE ? XGMII_IDLE : XGMII_ERROR;
        end
    end

    logic [63:0] rxd;
    logic [7:0]  rxc;

    always_comb begin
        rxd = {8{XGMII_ERROR}};
        rxc = 8'hFF;
        if (rx_header == SYNC_DATA) begin
            rxd = rx_payload;
            rxc = 8'h00;
        end else if (rx_header == SYNC_CTRL) begin
            if (rx_payload[7:0] == BT_CTRL) begin
                rxd = ctrl_chars;
            end else if (rx_payload[7:0] == BT_START_0) begin
                rxd = {rx_payload[63:8], XGMII_START};
                rxc = 8'h01;
            end else if (rx_payload[7:0] == BT_START_4) begin
                rxd = {rx_payload[63:40], XGMII_START, ctrl_chars[31:0]};
                rxc = 8'h1F;
            end else begin
                for (int k = 0; k < 8; k++) begin
                    if (rx_payload[7:0] == BT_TERM[k]) begin
                        rxd = ctrl_chars;
                        rxc = 8'(8'hFF << k);
                        for (int i = 0; i < k; i++) begin
                            rxd[8*i +: 8] = rx_payload[8 + 8*i +: 8];
                        end
                        rxd[8*k +: 8] = XGMII_TERM;
                    end
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (en) begin
            xgmii_rxd <= rxd;
            xgmii_rxc <= rxc;
        end
        if (rst) begin
            xgmii_rxd <= {8{XGMII_IDLE}};
            xgmii_rxc <= 8'hFF;
        end
    end

endmodule

`default_nettype wire
