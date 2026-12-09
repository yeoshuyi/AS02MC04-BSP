// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// 10GBASE-R / 25GBASE-R self-synchronising descrambler, G(x) = 1 + x^39 + x^58 (IEEE 802.3 49.2.10).
// Recovers DATA_W/64 block payloads per enabled cycle from the received bits only, so it locks after
// the first 58 bits. The sync headers are delayed by one cycle to stay aligned.

`default_nettype none

module bsp_baser_descrambler #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                     clk,
    input  wire                     en,

    input  wire  [DATA_W/32-1:0]    in_header,
    input  wire  [DATA_W-1:0]       in_payload,

    output logic [DATA_W/32-1:0]    out_header,
    output logic [DATA_W-1:0]       out_payload
);

    if (DATA_W == 0 || DATA_W % 64 != 0) begin : g_bad_data_w
        $error("bsp_baser_descrambler: DATA_W must be a multiple of 64");
    end

    logic [57:0] state;   // the last 58 received bits, state[57] most recent

    always_ff @(posedge clk) begin
        logic [DATA_W+57:0] s;
        s = {in_payload, state};
        if (en) begin
            out_header <= in_header;
            for (int i = 0; i < DATA_W; i++) begin
                out_payload[i] <= s[58 + i] ^ s[19 + i] ^ s[i];
            end
            state <= in_payload[DATA_W-1:DATA_W-58];
        end
    end

endmodule

`default_nettype wire
