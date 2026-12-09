// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Raw transceiver data to 66-bit block gearbox (receive), DATA_W/64 blocks per cycle.
// Collects the received bit stream (bit 0 first) and outputs DATA_W/64 blocks on 32 of every 33
// cycles. A pulse on slip drops one bit, moving the block boundary by one bit; the block-lock
// state machine uses it to search for the sync headers.

`default_nettype none

module bsp_baser_rx_gearbox #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                   clk,
    input  wire                   rst,

    input  wire  [DATA_W-1:0]     in_data,
    input  wire                   slip,

    output logic [DATA_W/32-1:0]  out_header,
    output logic [DATA_W-1:0]     out_payload,
    output logic                  out_valid
);

    if (DATA_W == 0 || DATA_W % 64 != 0) begin : g_bad_data_w
        $error("bsp_baser_rx_gearbox: DATA_W must be a multiple of 64");
    end

    localparam int unsigned BLOCKS = DATA_W / 64;
    localparam int unsigned OUT_W  = 66 * BLOCKS;
    localparam int unsigned BUF_W  = OUT_W + DATA_W;
    localparam int unsigned CNT_W  = $clog2(BUF_W) + 1;

    logic [BUF_W-1:0] buffer;   // received bits not yet output, oldest at bit 0
    logic [CNT_W-1:0] count;    // valid bits in buffer, always < OUT_W between cycles

    always_ff @(posedge clk) begin
        logic [BUF_W-1:0] merged;
        logic [CNT_W-1:0] total;
        merged = buffer | (BUF_W'(in_data) << count);
        total  = count + CNT_W'(DATA_W);
        if (slip) begin
            merged = merged >> 1;
            total  = total - 1'b1;
        end
        out_valid <= total >= CNT_W'(OUT_W);
        for (int b = 0; b < BLOCKS; b++) begin
            {out_payload[64*b +: 64], out_header[2*b +: 2]} <= merged[66*b +: 66];
        end
        if (total >= CNT_W'(OUT_W)) begin
            buffer <= merged >> OUT_W;
            count  <= total - CNT_W'(OUT_W);
        end else begin
            buffer <= merged;
            count  <= total;
        end
        if (rst) begin
            buffer    <= '0;
            count     <= '0;
            out_valid <= 1'b0;
        end
    end

endmodule

`default_nettype wire
