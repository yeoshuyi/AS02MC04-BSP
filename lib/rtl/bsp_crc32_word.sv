// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Ethernet CRC-32 (reflected, polynomial 0x04C11DB7) of one whole DATA_W-bit word, byte 0 first,
// without pre- or post-inversion: crc_out = CRC register after shifting in data, from crc_in.
// The update is linear over GF(2), so it is computed as a constant matrix at elaboration and each
// output bit becomes a single XOR reduction. That keeps the path to a few LUT levels where a
// bit-serial description can synthesise into a long chain.

`default_nettype none

module bsp_crc32_word #(
    parameter int unsigned DATA_W = 64
) (
    input  wire  [31:0]       crc_in,
    input  wire  [DATA_W-1:0] data,
    output logic [31:0]       crc_out
);

    if (DATA_W == 0 || DATA_W % 8 != 0) begin : g_bad_data_w
        $error("bsp_crc32_word: DATA_W must be a whole number of bytes");
    end

    localparam int unsigned IN_W = DATA_W + 32;
    typedef logic [31:0][IN_W-1:0] crc_map_t;

    function automatic logic [31:0] crc_serial(input logic [IN_W-1:0] x);
        logic [31:0] c;
        c = x[31:0];
        for (int i = 0; i < DATA_W / 8; i++) begin
            c = c ^ {24'd0, x[32 + 8*i +: 8]};
            for (int b = 0; b < 8; b++) begin
                c = c[0] ? (c >> 1) ^ 32'hEDB8_8320 : c >> 1;
            end
        end
        return c;
    endfunction

    // Column i of the map is the response to input bit i alone ({data, crc_in}, crc_in at bit 0).
    function automatic crc_map_t crc_map();
        crc_map_t    m;
        logic [31:0] col;
        for (int i = 0; i < IN_W; i++) begin
            col = crc_serial(IN_W'(1) << i);
            for (int j = 0; j < 32; j++) m[j][i] = col[j];
        end
        return m;
    endfunction

    localparam crc_map_t MAP = crc_map();

    always_comb begin
        for (int j = 0; j < 32; j++) begin
            crc_out[j] = ^({data, crc_in} & MAP[j]);
        end
    end

endmodule

`default_nettype wire
