// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R 64b/66b encoder (IEEE 802.3 clause 49.2.4): one 64-bit XGMII word per enabled cycle
// to one 66-bit block, registered. Bit 0 of every field is transmitted first.
// Supported block types: data, all-control, start on lane 0 or 4, terminate on any lane.
// Ordered sets are not generated; any other XGMII word is sent as an all-error control block.

`default_nettype none

module bsp_baser_encoder (
    input  wire         clk,
    input  wire         rst,
    input  wire         en,

    input  wire  [63:0] xgmii_txd,
    input  wire  [7:0]  xgmii_txc,

    output logic [1:0]  tx_header,
    output logic [63:0] tx_payload
);

    localparam logic [1:0] SYNC_DATA = 2'b10;
    localparam logic [1:0] SYNC_CTRL = 2'b01;

    localparam logic [7:0] XGMII_IDLE  = 8'h07;
    localparam logic [7:0] XGMII_START = 8'hFB;
    localparam logic [7:0] XGMII_TERM  = 8'hFD;
    localparam logic [6:0] CODE_IDLE   = 7'h00;
    localparam logic [6:0] CODE_ERROR  = 7'h1E;

    localparam logic [7:0] BT_CTRL    = 8'h1E;
    localparam logic [7:0] BT_START_4 = 8'h33;
    localparam logic [7:0] BT_START_0 = 8'h78;
    localparam logic [7:0] BT_TERM [8] = '{8'h87, 8'h99, 8'hAA, 8'hB4, 8'hCC, 8'hD2, 8'hE1, 8'hFF};

    // 7-bit control codes for all eight lanes; anything but idle is sent as error.
    logic [55:0] codes;
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            codes[7*i +: 7] = xgmii_txd[8*i +: 8] == XGMII_IDLE ? CODE_IDLE : CODE_ERROR;
        end
    end

    logic [1:0]  header;
    logic [63:0] payload;

    always_comb begin
        header  = SYNC_CTRL;
        payload = {{8{CODE_ERROR}}, BT_CTRL};
        if (xgmii_txc == 8'h00) begin
            header  = SYNC_DATA;
            payload = xgmii_txd;
        end else if (xgmii_txc == 8'h01 && xgmii_txd[7:0] == XGMII_START) begin
            payload = {xgmii_txd[63:8], BT_START_0};
        end else if (xgmii_txc == 8'h1F && xgmii_txd[39:32] == XGMII_START) begin
            payload = {xgmii_txd[63:40], 4'd0, codes[27:0], BT_START_4};
        end else if (xgmii_txc == 8'hFF && xgmii_txd[7:0] != XGMII_TERM) begin
            payload = {codes, BT_CTRL};
        end else begin
            // Terminate on lane k: data on lanes 0..k-1, control on lanes k..7. The data bytes follow
            // the block type, the control codes of lanes k+1..7 fill the top, zeros pad the middle.
            for (int k = 0; k < 8; k++) begin
                if (xgmii_txc == 8'(8'hFF << k) && xgmii_txd[8*k +: 8] == XGMII_TERM) begin
                    payload = 64'(BT_TERM[k]);
                    for (int i = 0; i < k; i++) begin
                        payload[8 + 8*i +: 8] = xgmii_txd[8*i +: 8];
                    end
                    for (int i = k + 1; i < 8; i++) begin
                        payload[8 + 7*i +: 7] = codes[7*i +: 7];
                    end
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (en) begin
            tx_header  <= header;
            tx_payload <= payload;
        end
        if (rst) begin
            tx_header  <= SYNC_CTRL;
            tx_payload <= {{8{CODE_IDLE}}, BT_CTRL};
        end
    end

endmodule

`default_nettype wire
