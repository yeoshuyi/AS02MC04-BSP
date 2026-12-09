// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R / 25GBASE-R self-synchronising scrambler, G(x) = 1 + x^39 + x^58 (IEEE 802.3 49.2.6).
// Scrambles DATA_W/64 block payloads per enabled cycle (block 0 first, bit 0 first), registered.
// The sync headers are not scrambled; they are delayed by one cycle to stay aligned.

`default_nettype none

module bsp_baser_scrambler #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                     clk,
    input  wire                     rst,
    input  wire                     en,

    input  wire  [DATA_W/32-1:0]    in_header,
    input  wire  [DATA_W-1:0]       in_payload,

    output logic [DATA_W/32-1:0]    out_header,
    output logic [DATA_W-1:0]       out_payload
);

    if (DATA_W == 0 || DATA_W % 64 != 0) begin : g_bad_data_w
        $error("bsp_baser_scrambler: DATA_W must be a multiple of 64");
    end

    logic [57:0] state;   // the last 58 scrambled bits, state[57] most recent

    // Scrambled bit i depends on scrambled bits i-39 and i-58, which may belong to this same word.
    logic [DATA_W-1:0] scrambled;
    always_comb begin
        logic [DATA_W+57:0] s;   // s[57:0]: previous bits, s[58 + i]: scrambled bit i
        s = {{DATA_W{1'b0}}, state};
        for (int i = 0; i < DATA_W; i++) begin
            s[58 + i] = in_payload[i] ^ s[19 + i] ^ s[i];
        end
        scrambled = s[DATA_W+57:58];
    end

    always_ff @(posedge clk) begin
        if (en) begin
            out_header  <= in_header;
            out_payload <= scrambled;
            state       <= scrambled[DATA_W-1:DATA_W-58];
        end
        if (rst) begin
            state <= '1;
        end
    end

endmodule

`default_nettype wire
