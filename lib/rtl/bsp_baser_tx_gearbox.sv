// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 66-bit block to raw transceiver data gearbox (transmit), DATA_W/64 blocks per cycle.
// Every cycle one DATA_W-bit word is sent; DATA_W/64 blocks are taken on 32 of every 33 cycles
// (in_ready low on the 33rd). The upstream pipeline must present new blocks whenever in_ready is
// high: tie the PCS and MAC clock enables to in_ready. Block 0 and bit 0 are transmitted first.

`default_nettype none

module bsp_baser_tx_gearbox #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                   clk,
    input  wire                   rst,

    input  wire  [DATA_W/32-1:0]  in_header,
    input  wire  [DATA_W-1:0]     in_payload,
    output logic                  in_ready,

    output logic [DATA_W-1:0]     out_data
);

    if (DATA_W == 0 || DATA_W % 64 != 0) begin : g_bad_data_w
        $error("bsp_baser_tx_gearbox: DATA_W must be a multiple of 64");
    end

    localparam int unsigned BLOCKS = DATA_W / 64;
    localparam int unsigned IN_W   = 66 * BLOCKS;
    localparam int unsigned CNT_W  = $clog2(DATA_W) + 1;

    logic [2*DATA_W-1:0] buffer;   // bits not yet sent, oldest at bit 0
    logic [CNT_W-1:0]    count;    // valid bits in buffer: 0, 2*BLOCKS, ..., DATA_W

    // The input blocks in transmission order: {payload, header} per block, block 0 at bit 0.
    logic [IN_W-1:0] blocks;
    always_comb begin
        for (int b = 0; b < BLOCKS; b++) begin
            blocks[66*b +: 66] = {in_payload[64*b +: 64], in_header[2*b +: 2]};
        end
    end

    assign in_ready = count != CNT_W'(DATA_W);

    always_ff @(posedge clk) begin
        logic [2*DATA_W-1:0] merged;
        merged = buffer;
        if (in_ready) begin
            merged = buffer | ((2*DATA_W)'(blocks) << count);
        end
        out_data <= merged[DATA_W-1:0];
        buffer   <= {{DATA_W{1'b0}}, merged[2*DATA_W-1:DATA_W]};
        count    <= in_ready ? count + CNT_W'(2 * BLOCKS) : '0;
        if (rst) begin
            buffer <= '0;
            count  <= '0;
        end
    end

endmodule

`default_nettype wire
