// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Checker for frames from bsp_eth_pkt_gen (AXI4-Stream, 64 or 128 bits, no back-pressure).
// A frame is good when tuser is low on its last beat, the destination is broadcast, the EtherType
// is 0x88B5, and every 8-byte unit k >= 2 matches {sequence, k}. Other frames count as bad.
// seq_errors counts good frames whose sequence number is not the previous good one plus one
// (lost or reordered frames); the first good frame after reset only sets the reference.

`default_nettype none

module bsp_eth_pkt_check #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                  clk,
    input  wire                  rst,

    input  wire  [DATA_W-1:0]    s_axis_tdata,
    input  wire  [DATA_W/8-1:0]  s_axis_tkeep,
    input  wire                  s_axis_tvalid,
    input  wire                  s_axis_tlast,
    input  wire                  s_axis_tuser,

    output logic [31:0]          frames_ok,
    output logic [31:0]          frames_bad,
    output logic [31:0]          seq_errors
);

    if (!(DATA_W inside {64, 128})) begin : g_bad_data_w
        $error("bsp_eth_pkt_check: DATA_W must be 64 or 128");
    end

    localparam int unsigned W     = DATA_W / 8;
    localparam int unsigned UNITS = W / 8;
    localparam int unsigned SEQ_WORD = 2 / UNITS;        // word holding unit 2
    localparam int unsigned SEQ_UNIT = 2 % UNITS;

    logic [10:0] word;
    logic [31:0] seq, last_seq;
    logic        mismatch, have_last_seq;

    // The sequence number of this frame: from unit 2 in its word, from the register afterwards.
    wire [31:0] frame_seq = word == 11'(SEQ_WORD) ? s_axis_tdata[64*SEQ_UNIT + 32 +: 32] : seq;

    logic beat_bad;
    always_comb begin
        beat_bad = 1'b0;
        for (int u = 0; u < UNITS; u++) begin
            logic [10:0] k;
            logic [63:0] expected, mask;
            k = 11'(32'(word) * UNITS + u);
            for (int i = 0; i < 8; i++) begin
                mask[8*i +: 8] = {8{s_axis_tkeep[8*u + i]}};
            end
            expected = {frame_seq, 21'd0, k};
            if (k == 11'd0) begin
                expected = {16'd0, 48'hFFFF_FFFF_FFFF};
                mask     = mask & {16'd0, {48{1'b1}}};
            end else if (k == 11'd1) begin
                expected = {16'd0, 8'hB5, 8'h88, 32'd0};
                mask     = mask & {16'd0, {16{1'b1}}, 32'd0};
            end
            if (((s_axis_tdata[64*u +: 64] ^ expected) & mask) != '0) beat_bad = 1'b1;
        end
    end

    wire frame_bad = mismatch || beat_bad || s_axis_tuser || word < 11'(SEQ_WORD);

    always_ff @(posedge clk) begin
        if (s_axis_tvalid) begin
            if (word == 11'(SEQ_WORD)) seq <= frame_seq;
            if (s_axis_tlast) begin
                word     <= '0;
                mismatch <= 1'b0;
                if (frame_bad) begin
                    frames_bad <= frames_bad + 1'b1;
                end else begin
                    frames_ok     <= frames_ok + 1'b1;
                    last_seq      <= frame_seq;
                    have_last_seq <= 1'b1;
                    if (have_last_seq && frame_seq != last_seq + 1'b1) seq_errors <= seq_errors + 1'b1;
                end
            end else begin
                word     <= word == 11'h7FF ? word : word + 1'b1;
                mismatch <= mismatch || beat_bad;
            end
        end
        if (rst) begin
            word          <= '0;
            mismatch      <= 1'b0;
            have_last_seq <= 1'b0;
            frames_ok     <= '0;
            frames_bad    <= '0;
            seq_errors    <= '0;
        end
    end

endmodule

`default_nettype wire
