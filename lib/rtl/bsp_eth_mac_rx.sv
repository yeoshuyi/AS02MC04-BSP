// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Ethernet receive MAC: XGMII-style parallel interface in, AXI4-Stream out.
//   DATA_W =  64: 10GBASE-R (XGMII, 8 lanes, 161.13 MHz)
//   DATA_W = 128: 25GBASE-R (16 lanes, 201.42 MHz)
// * accepts a start character on any 4-byte lane boundary, as sent by link partners using deficit
//   idle count, including a frame end and the next start in the same word
// * strips the preamble, SFD and FCS; tuser = 1 on the last beat marks a bad FCS, an error
//   character, or a frame ended by anything other than a terminate character
// * frames under the 64-byte minimum are passed on, not discarded as runts; only a frame with no
//   data before its FCS is dropped
// * no back-pressure: the AXI4-Stream sink must accept a beat on every cycle it is valid
// * clk_en qualifies the XGMII input (the 64b/66b gearbox delivers 32 blocks in 33 cycles)
//
// Structure:
//   align : the input is written into a small ring buffer of 4-byte quads; a read pointer skips idles
//           and the preamble so that every frame's data starts on lane 0 of an aligned word. A start
//           and the frame's first data word are taken in one cycle so that back-to-back frames with
//           the minimum gap never fall behind.
//   frame : the FCS is only known at the terminate character, so each data word is held for one word
//           and sent once the next word shows how many of its bytes are payload.
//   fcs   : CRC of the last bytes over two stages, then the check; data beats are delayed to match.

`default_nettype none

module bsp_eth_mac_rx #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                  clk,
    input  wire                  rst,
    input  wire                  clk_en,

    input  wire  [DATA_W-1:0]    xgmii_rxd,
    input  wire  [DATA_W/8-1:0]  xgmii_rxc,

    output logic [DATA_W-1:0]    m_axis_tdata,
    output logic [DATA_W/8-1:0]  m_axis_tkeep,
    output logic                 m_axis_tvalid,
    output logic                 m_axis_tlast,
    output logic                 m_axis_tuser
);

    if (!(DATA_W inside {64, 128})) begin : g_bad_data_w
        $error("bsp_eth_mac_rx: DATA_W must be 64 or 128");
    end

    localparam int unsigned W      = DATA_W / 8;        // lanes per word
    localparam int unsigned QW     = W / 4;             // quads per word
    localparam int unsigned RING_Q = 4 * QW;            // ring size in quads (four words)
    localparam int unsigned EXT_Q  = 2 * QW + 1;        // quads visible to the aligner
    localparam int unsigned PTR_W  = $clog2(RING_Q) + 1;
    localparam int unsigned LANE_W = $clog2(W) + 1;     // a lane number, or W for "none"

    localparam logic [7:0]  XGMII_START = 8'hFB;
    localparam logic [7:0]  XGMII_TERM  = 8'hFD;
    localparam logic [31:0] CRC_RESIDUE = 32'hDEBB_20E3;   // CRC register after data + valid FCS

    function automatic logic [31:0] crc32(input logic [31:0] crc, input logic [DATA_W-1:0] d, input int unsigned n);
        for (int i = 0; i < n; i++) begin
            crc = crc ^ {24'd0, d[8*i +: 8]};
            for (int b = 0; b < 8; b++) begin
                crc = crc[0] ? (crc >> 1) ^ 32'hEDB8_8320 : crc >> 1;
            end
        end
        return crc;
    endfunction

    function automatic logic [W-1:0] keep_bytes(input int unsigned n);
        return W'((2 ** n) - 1);
    endfunction

    // ------------------------------------------------------------------ align
    logic [35:0]      ring [RING_Q];    // {ctrl[3:0], data[31:0]} per quad
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic             in_frame;

    wire [PTR_W-1:0] avail = wr_ptr - rd_ptr;

    always_ff @(posedge clk) begin
        if (clk_en) begin
            for (int j = 0; j < QW; j++) begin
                ring[(32'(wr_ptr) + j) % RING_Q] <= {xgmii_rxc[4*j +: 4], xgmii_rxd[32*j +: 32]};
            end
        end
    end

    logic [35:0] ext [EXT_Q];
    always_comb begin
        for (int j = 0; j < EXT_Q; j++) begin
            ext[j] = ring[(32'(rd_ptr) + j) % RING_Q];
        end
    end

    // First quad of the current window that starts with a start character.
    logic             start_found;
    logic [PTR_W-1:0] start_quad;
    always_comb begin
        start_found = 1'b0;
        start_quad  = '0;
        for (int j = QW - 1; j >= 0; j--) begin
            if (ext[j][32] && ext[j][7:0] == XGMII_START && 32'(avail) > j) begin
                start_found = 1'b1;
                start_quad  = PTR_W'(j);
            end
        end
    end

    // The data window: the window itself inside a frame, or the word after a start and its preamble.
    logic [PTR_W-1:0]  data_offset;
    logic [DATA_W-1:0] win_d;
    logic [W-1:0]      win_c;
    always_comb begin
        data_offset = in_frame ? '0 : start_quad + PTR_W'(2);
        for (int j = 0; j < QW; j++) begin
            {win_c[4*j +: 4], win_d[32*j +: 32]} = ext[32'(data_offset) + j];
        end
    end

    logic [LANE_W-1:0] win_ctrl_lane;   // first control lane of the data window, W = none
    always_comb begin
        win_ctrl_lane = LANE_W'(W);
        for (int i = W - 1; i >= 0; i--) begin
            if (win_c[i]) win_ctrl_lane = LANE_W'(i);
        end
    end

    wire win_ready = in_frame ? 32'(avail) >= QW
                              : start_found && 32'(avail) >= 32'(start_quad) + 2 + QW;

    // Aligned word to the frame stage.
    logic              a_valid, a_sof, a_term;
    logic [DATA_W-1:0] a_data;
    logic [LANE_W-1:0] a_ctrl_lane;

    always_ff @(posedge clk) begin
        a_valid <= 1'b0;
        if (win_ready) begin
            a_valid     <= 1'b1;
            a_sof       <= !in_frame;
            a_data      <= win_d;
            a_ctrl_lane <= win_ctrl_lane;
            a_term      <= win_ctrl_lane != LANE_W'(W) && win_d[8*win_ctrl_lane[LANE_W-2:0] +: 8] == XGMII_TERM;
            if (win_ctrl_lane == LANE_W'(W)) begin
                in_frame <= 1'b1;
                rd_ptr   <= rd_ptr + data_offset + PTR_W'(QW);
            end else begin
                // The frame ends here; the rest of the quad holding the control character is idle.
                in_frame <= 1'b0;
                rd_ptr   <= rd_ptr + data_offset + PTR_W'((32'(win_ctrl_lane) + 4) / 4);
            end
        end else if (!in_frame) begin
            // Skip idles up to a start character still waiting for its preamble and first data word.
            if (start_found) begin
                rd_ptr <= rd_ptr + start_quad;
            end else begin
                rd_ptr <= rd_ptr + (32'(avail) < QW ? avail : PTR_W'(QW));
            end
        end
        if (clk_en) begin
            wr_ptr <= wr_ptr + PTR_W'(QW);
        end
        if (rst) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            in_frame <= 1'b0;
            a_valid  <= 1'b0;
        end
    end

    // ------------------------------------------------------------------ frame
    typedef struct packed {
        logic              valid;
        logic [DATA_W-1:0] data;
        logic [W-1:0]      keep;
        logic              last;
        logic              bad;      // known bad without the FCS check (error or unexpected control)
        logic              check;    // last beat whose tuser comes from the FCS check
        logic              tag;      // selects the FCS result of this beat's frame
    } beat_t;

    logic              held, tail_pending;
    logic [DATA_W-1:0] held_d, tail_d;
    logic [W-1:0]      tail_keep;
    logic              tail_tag, tail_bad;
    logic [31:0]       crc;
    logic              tag;           // alternates per frame end, so two results can be in flight
    beat_t             beat;

    // FCS check pipeline input: CRC before the terminate word, the word and its data byte count.
    logic              f_valid;
    logic [31:0]       f_crc;
    logic [DATA_W-1:0] f_data;
    logic [LANE_W-1:0] f_bytes;
    logic              f_tag;

    wire [31:0] crc_cur = a_sof ? 32'hFFFF_FFFF : crc;
    wire [31:0] crc_word;

    bsp_crc32_word #(.DATA_W(DATA_W)) crc_word_i (.crc_in(crc_cur), .data(a_data), .crc_out(crc_word));

    always_ff @(posedge clk) begin
        beat    <= '0;
        f_valid <= 1'b0;
        if (tail_pending) begin
            beat         <= '{valid: 1'b1, data: tail_d, keep: tail_keep, last: 1'b1, bad: tail_bad,
                              check: !tail_bad, tag: tail_tag};
            tail_pending <= 1'b0;
        end
        if (a_valid) begin
            if (a_sof) held <= 1'b0;
            if (a_ctrl_lane == LANE_W'(W)) begin
                crc    <= crc_word;
                held_d <= a_data;
                held   <= 1'b1;
                if (held && !a_sof) begin
                    beat <= '{valid: 1'b1, data: held_d, keep: '1, last: 1'b0, bad: 1'b0, check: 1'b0, tag: 1'b0};
                end
            end else begin
                held <= 1'b0;
                if (!a_term) begin
                    if (held && !a_sof) begin
                        beat <= '{valid: 1'b1, data: held_d, keep: '1, last: 1'b1, bad: 1'b1, check: 1'b0, tag: 1'b0};
                    end else begin
                        // Nothing is held yet: send this word as a one-beat bad frame, so the frame
                        // is counted as bad instead of disappearing.
                        tail_d       <= a_data;
                        tail_bad     <= 1'b1;
                        tail_keep    <= '1;
                        tail_pending <= 1'b1;
                    end
                end else begin
                    f_valid <= 1'b1;
                    f_crc   <= crc_cur;
                    f_data  <= a_data;
                    f_bytes <= a_ctrl_lane;
                    f_tag   <= tag;
                    tag     <= ~tag;
                    if (a_ctrl_lane > LANE_W'(4)) begin
                        // The FCS ends in this word; its first (lane - 4) bytes are payload.
                        if (held && !a_sof) begin
                            beat <= '{valid: 1'b1, data: held_d, keep: '1, last: 1'b0, bad: 1'b0, check: 1'b0,
                                      tag: 1'b0};
                        end
                        tail_d       <= a_data;
                        tail_bad     <= 1'b0;
                        tail_tag     <= tag;
                        tail_keep    <= keep_bytes(32'(a_ctrl_lane) - 4);
                        tail_pending <= 1'b1;
                    end else if (held && !a_sof) begin
                        // The FCS started in the held word, which carries the last (W - 4 + lane) bytes.
                        beat <= '{valid: 1'b1, data: held_d, keep: keep_bytes(W - 4 + 32'(a_ctrl_lane)),
                                  last: 1'b1, bad: 1'b0, check: 1'b1, tag: tag};
                    end
                end
            end
        end
        if (rst) begin
            tag          <= 1'b0;
            held         <= 1'b0;
            tail_pending <= 1'b0;
            beat         <= '0;
            f_valid      <= 1'b0;
        end
    end

    // ------------------------------------------------------------------ fcs
    logic [31:0]       c1_crc;
    logic [DATA_W-1:0] c1_data;
    logic [LANE_W-1:0] c1_bytes;
    logic              c1_valid, c1_tag;
    logic [1:0]        fcs_bad;           // per tag
    beat_t             beat_d1, beat_d2;

    always_ff @(posedge clk) begin
        logic [31:0] c;
        // Bytes 0..7 of the terminate word.
        c = f_crc;
        for (int k = 1; k <= 8; k++) begin
            if (32'(f_bytes) == k || (k == 8 && 32'(f_bytes) > 8)) c = crc32(f_crc, f_data, k);
        end
        c1_crc   <= c;
        c1_data  <= f_data;
        c1_bytes <= f_bytes;
        c1_valid <= f_valid;
        c1_tag   <= f_tag;
        // Bytes 8..15 (128-bit only), then the residue check.
        c = c1_crc;
        for (int k = 1; k <= 8; k++) begin
            if (W > 8 && 32'(c1_bytes) == 8 + k) c = crc32(c1_crc, c1_data >> 64, k);
        end
        if (c1_valid) fcs_bad[c1_tag] <= c != CRC_RESIDUE;

        beat_d1 <= beat;
        beat_d2 <= beat_d1;
        if (rst) begin
            c1_valid <= 1'b0;
            beat_d1  <= '0;
            beat_d2  <= '0;
        end
    end

    always_ff @(posedge clk) begin
        m_axis_tvalid <= beat_d2.valid;
        m_axis_tdata  <= beat_d2.data;
        m_axis_tkeep  <= beat_d2.keep;
        m_axis_tlast  <= beat_d2.last;
        m_axis_tuser  <= beat_d2.last && (beat_d2.bad || (beat_d2.check && fcs_bad[beat_d2.tag]));
        if (rst) m_axis_tvalid <= 1'b0;
    end

endmodule

`default_nettype wire
