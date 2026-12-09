// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Ethernet test-frame generator (AXI4-Stream, 64 or 128 bits), for link tests with bsp_eth_pkt_check.
// While enabled it sends back-to-back broadcast frames of frame_len bytes (60..9000, FCS excluded):
//   bytes  0..5      destination FF:FF:FF:FF:FF:FF
//   bytes  6..11     source SRC_MAC
//   bytes 12..13     EtherType 0x88B5 (IEEE local experimental)
//   bytes 14..15     zero
//   bytes 8k..8k+7   for k >= 2: {sequence number, k}, 32 bits each, little-endian
// The sequence number increments per frame. frame_len is sampled at the start of each frame.

`default_nettype none

module bsp_eth_pkt_gen #(
    parameter int unsigned DATA_W  = 64,
    parameter logic [47:0] SRC_MAC = 48'h02_00_00_00_00_01
) (
    input  wire                  clk,
    input  wire                  rst,

    input  wire                  enable,
    input  wire  [13:0]          frame_len,

    output logic [DATA_W-1:0]    m_axis_tdata,
    output logic [DATA_W/8-1:0]  m_axis_tkeep,
    output logic                 m_axis_tvalid,
    input  wire                  m_axis_tready,
    output logic                 m_axis_tlast,
    output logic                 m_axis_tuser,

    output logic [31:0]          frame_count
);

    if (!(DATA_W inside {64, 128})) begin : g_bad_data_w
        $error("bsp_eth_pkt_gen: DATA_W must be 64 or 128");
    end

    localparam int unsigned W     = DATA_W / 8;
    localparam int unsigned UNITS = W / 8;                 // 8-byte pattern units per word
    localparam int unsigned SHIFT = $clog2(W);
    localparam logic [15:0] ETHERTYPE = 16'h88B5;

    // Frame header bytes 0..15 in transmission order (byte 0 in bits 7:0).
    function automatic logic [127:0] header(input logic [47:0] src);
        logic [127:0] h;
        h = '0;
        for (int i = 0; i < 6; i++) begin
            h[8*i +: 8]      = 8'hFF;
            h[48 + 8*i +: 8] = src[40 - 8*i +: 8];
        end
        h[96 +: 8]  = ETHERTYPE[15:8];
        h[104 +: 8] = ETHERTYPE[7:0];
        return h;
    endfunction

    localparam logic [127:0] HEADER = header(SRC_MAC);

    logic [31:0] seq;
    logic [10:0] word, last_word;
    logic [W-1:0] last_keep;

    always_comb begin
        for (int u = 0; u < UNITS; u++) begin
            logic [10:0] k;
            k = 11'(32'(word) * UNITS + u);
            m_axis_tdata[64*u +: 64] = k < 11'd2 ? HEADER[64*k[0] +: 64] : {seq, 21'd0, k};
        end
        m_axis_tlast = word == last_word;
        m_axis_tkeep = m_axis_tlast ? last_keep : '1;
    end
    assign m_axis_tuser = 1'b0;

    always_ff @(posedge clk) begin
        if (!m_axis_tvalid) begin
            if (enable) begin
                logic [13:0] len;
                len           = frame_len < 14'd60 ? 14'd60 : (frame_len > 14'd9000 ? 14'd9000 : frame_len);
                last_word     <= 11'((len - 1'b1) >> SHIFT);
                last_keep     <= W'((2 ** (32'(len - 1'b1) % W + 1)) - 1);
                word          <= '0;
                m_axis_tvalid <= 1'b1;
            end
        end else if (m_axis_tready) begin
            if (m_axis_tlast) begin
                m_axis_tvalid <= 1'b0;
                seq           <= seq + 1'b1;
                frame_count   <= frame_count + 1'b1;
            end else begin
                word <= word + 1'b1;
            end
        end
        if (rst) begin
            m_axis_tvalid <= 1'b0;
            word          <= '0;
            seq           <= '0;
            frame_count   <= '0;
        end
    end

endmodule

`default_nettype wire
