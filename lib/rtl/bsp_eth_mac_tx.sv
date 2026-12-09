// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Ethernet transmit MAC: AXI4-Stream in, XGMII-style parallel interface out.
//   DATA_W =  64: 10GBASE-R (XGMII, 8 lanes, 161.13 MHz)
//   DATA_W = 128: 25GBASE-R (16 lanes, 201.42 MHz)
// * adds the preamble and SFD, pads frames to the 60-byte minimum, appends the FCS
// * at least 12 bytes of inter-frame gap, no deficit idle count. Each frame's data starts on lane 0
//   of a word: the start character is on lane 0 (64-bit) or lane 8 (128-bit), with the preamble
//   in the lanes before the next word
// * tuser = 1 on the last beat sends the frame with an inverted (bad) FCS
// * clk_en qualifies every cycle; tie it to the PCS ready (the 64b/66b gearbox pauses 1 in 33)
// The AXI4-Stream source must deliver a frame without gaps once it has started (tvalid stays high
// from the first beat to tlast). A gap aborts the frame with an error character, and the rest of
// that frame is discarded. tkeep must be all ones except on the last beat, where it is contiguous
// from bit 0.
//
// Pipeline (every stage advances on clk_en, latency 4 words):
//   framing   : frame state machine, padding, running CRC of whole words -> word descriptor
//   crc_lo/hi : CRC of the last data bytes of a frame, at most 8 bytes per stage
//   output    : FCS and terminate character placement, spill into a second word

`default_nettype none

module bsp_eth_mac_tx #(
    parameter int unsigned DATA_W = 64
) (
    input  wire                  clk,
    input  wire                  rst,
    input  wire                  clk_en,

    input  wire  [DATA_W-1:0]    s_axis_tdata,
    input  wire  [DATA_W/8-1:0]  s_axis_tkeep,
    input  wire                  s_axis_tvalid,
    output logic                 s_axis_tready,
    input  wire                  s_axis_tlast,
    input  wire                  s_axis_tuser,

    output logic [DATA_W-1:0]    xgmii_txd,
    output logic [DATA_W/8-1:0]  xgmii_txc
);

    if (!(DATA_W inside {64, 128})) begin : g_bad_data_w
        $error("bsp_eth_mac_tx: DATA_W must be 64 or 128");
    end

    localparam int unsigned W          = DATA_W / 8;         // lanes (bytes) per word
    localparam int unsigned MIN_BYTES  = 60;                 // minimum frame length without FCS
    localparam int unsigned IFG        = 12;
    localparam int unsigned START_LANE = W - 8;              // the preamble fills the top 8 lanes

    localparam logic [7:0] XGMII_IDLE  = 8'h07;
    localparam logic [7:0] XGMII_START = 8'hFB;
    localparam logic [7:0] XGMII_TERM  = 8'hFD;
    localparam logic [7:0] XGMII_ERROR = 8'hFE;
    localparam logic [63:0] PREAMBLE   = {8'hD5, {6{8'h55}}, XGMII_START};

    localparam logic [DATA_W-1:0] IDLE_WORD  = {W{XGMII_IDLE}};
    localparam logic [DATA_W-1:0] START_WORD = (W == 8) ? DATA_W'(PREAMBLE)
                                                        : DATA_W'({PREAMBLE, {8{XGMII_IDLE}}});
    localparam logic [W-1:0]      START_CTRL = W'((2 << START_LANE) - 1);

    // CRC-32 (IEEE 802.3, reflected) of the first n bytes of d.
    function automatic logic [31:0] crc32(input logic [31:0] crc, input logic [DATA_W-1:0] d, input int unsigned n);
        for (int i = 0; i < n; i++) begin
            crc = crc ^ {24'd0, d[8*i +: 8]};
            for (int b = 0; b < 8; b++) begin
                crc = crc[0] ? (crc >> 1) ^ 32'hEDB8_8320 : crc >> 1;
            end
        end
        return crc;
    endfunction

    // Idle words needed after a word whose terminate character is on lane term_lane, so that the
    // terminate character plus idles before the next start character add up to at least IFG bytes.
    function automatic logic [1:0] ifg_words(input int unsigned term_lane);
        int gap;
        gap = int'(W - term_lane) + int'(START_LANE);
        return gap >= int'(IFG) ? 2'd0 : 2'((int'(IFG) - gap + int'(W) - 1) / int'(W));
    endfunction

    // Word descriptor passed down the pipeline.
    typedef enum logic [2:0] {K_IDLE, K_START, K_DATA, K_END, K_TAIL, K_ERROR} kind_t;
    typedef struct packed {
        kind_t             kind;
        logic [DATA_W-1:0] data;     // K_DATA: whole word; K_END: last data bytes, zero above n
        logic [4:0]        n;        // K_END: number of data bytes in the word (1..W)
        logic [31:0]       crc;      // K_END: running CRC
        logic              bad;      // K_END: send an inverted FCS
    } desc_t;

    // ------------------------------------------------------------------ framing
    typedef enum logic [2:0] {S_IDLE, S_DATA, S_PAD, S_TAIL, S_DROP} state_t;
    state_t     state;
    logic [31:0] crc;
    logic [6:0] byte_cnt;      // bytes sent so far, saturating at MIN_BYTES
    logic [1:0] idle_words;    // idle words still owed before the next start
    logic       bad_fcs;       // tuser of a padded frame, held until its end
    desc_t      d_frame;

    assign s_axis_tready = clk_en && (state == S_DATA || state == S_DROP);

    logic [4:0] last_bytes;
    always_comb begin
        last_bytes = 5'd0;
        for (int i = 0; i < W; i++) begin
            if (s_axis_tkeep[i]) last_bytes = 5'(i + 1);
        end
    end

    logic [DATA_W-1:0] beat_data;   // tdata with bytes outside tkeep zeroed (pads a short last beat)
    always_comb begin
        for (int i = 0; i < W; i++) begin
            beat_data[8*i +: 8] = s_axis_tkeep[i] ? s_axis_tdata[8*i +: 8] : 8'h00;
        end
    end

    // Ending a frame: n data bytes (padding included) in the final word.
    logic [4:0] end_n;
    logic       end_spill;
    logic [1:0] end_ifg;
    always_comb begin
        if (state == S_PAD || byte_cnt + 7'(last_bytes) < 7'(MIN_BYTES)) begin
            end_n = 5'(MIN_BYTES - 32'(byte_cnt));
        end else begin
            end_n = last_bytes;
        end
        end_spill = 32'(end_n) + 4 >= W;
        end_ifg   = 2'd0;
        for (int n = 1; n <= W; n++) begin
            if (end_n == 5'(n)) end_ifg = ifg_words((n + 4) % W);
        end
    end

    function automatic desc_t end_desc(input logic [DATA_W-1:0] data, input logic [4:0] n,
                                       input logic [31:0] c, input logic bad);
        return '{kind: K_END, data: data, n: n, crc: c, bad: bad};
    endfunction

    function automatic desc_t simple_desc(input kind_t kind, input logic [DATA_W-1:0] data);
        return '{kind: kind, data: data, n: 5'd0, crc: 32'd0, bad: 1'b0};
    endfunction

    // Running CRC over a whole word: the beat in S_DATA, zero padding in S_PAD.
    wire [31:0] crc_word;

    bsp_crc32_word #(.DATA_W(DATA_W)) crc_word_i (
        .crc_in(crc), .data(state == S_PAD ? '0 : beat_data), .crc_out(crc_word)
    );

    always_ff @(posedge clk) begin
        if (clk_en) begin
            d_frame <= simple_desc(K_IDLE, '0);
            case (state)
                S_IDLE: begin
                    if (idle_words != 2'd0) begin
                        idle_words <= idle_words - 1'b1;
                    end else if (s_axis_tvalid) begin
                        d_frame  <= simple_desc(K_START, '0);
                        crc      <= '1;
                        byte_cnt <= '0;
                        state    <= S_DATA;
                    end
                end
                S_DATA: begin
                    if (!s_axis_tvalid) begin
                        d_frame    <= simple_desc(K_ERROR, '0);
                        idle_words <= 2'd1;
                        state      <= S_DROP;
                    end else if (!s_axis_tlast || byte_cnt + 7'(W) < 7'(MIN_BYTES)) begin
                        // A whole word that does not end the frame (a short last beat is padded).
                        d_frame  <= simple_desc(K_DATA, beat_data);
                        crc      <= crc_word;
                        byte_cnt <= byte_cnt >= 7'(MIN_BYTES) ? 7'(MIN_BYTES) : byte_cnt + 7'(W);
                        bad_fcs  <= s_axis_tuser;
                        if (s_axis_tlast) state <= S_PAD;
                    end else begin
                        d_frame    <= end_desc(beat_data, end_n, crc, s_axis_tuser);
                        idle_words <= end_ifg;
                        state      <= end_spill ? S_TAIL : S_IDLE;
                    end
                end
                S_PAD: begin
                    if (byte_cnt + 7'(W) < 7'(MIN_BYTES)) begin
                        d_frame  <= simple_desc(K_DATA, '0);
                        crc      <= crc_word;
                        byte_cnt <= byte_cnt + 7'(W);
                    end else begin
                        d_frame    <= end_desc('0, end_n, crc, bad_fcs);
                        idle_words <= end_ifg;
                        state      <= end_spill ? S_TAIL : S_IDLE;
                    end
                end
                S_TAIL: begin
                    d_frame <= simple_desc(K_TAIL, '0);
                    state   <= S_IDLE;
                end
                S_DROP: begin
                    if (s_axis_tvalid && s_axis_tlast) state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
        if (rst) begin
            state      <= S_IDLE;
            idle_words <= '0;
            d_frame    <= simple_desc(K_IDLE, '0);
        end
    end

    // ------------------------------------------------------------------ CRC of the last bytes
    // Stage s adds bytes 8*s .. 8*s+7 of a K_END word (those below n) to its CRC.
    function automatic desc_t crc_step(input desc_t d, input int unsigned first);
        desc_t r;
        r = d;
        if (d.kind == K_END) begin
            for (int k = 1; k <= 8; k++) begin
                if (32'(d.n) == first + k || (k == 8 && 32'(d.n) > first + 8)) begin
                    r.crc = crc32(d.crc, d.data >> (8 * first), k);
                end
            end
        end
        return r;
    endfunction

    desc_t d_crc_lo, d_crc_hi;
    always_ff @(posedge clk) begin
        if (clk_en) begin
            d_crc_lo <= crc_step(d_frame, 0);
            d_crc_hi <= (W > 8) ? crc_step(d_crc_lo, 8) : d_crc_lo;
        end
        if (rst) begin
            d_crc_lo <= simple_desc(K_IDLE, '0);
            d_crc_hi <= simple_desc(K_IDLE, '0);
        end
    end

    // ------------------------------------------------------------------ output
    // A frame end is n data bytes, the FCS and the terminate character over two words.
    logic [2*DATA_W-1:0] end_txd;
    logic [2*W-1:0]      end_txc;
    always_comb begin
        logic [31:0] fcs;
        fcs     = ~d_crc_hi.crc ^ {32{d_crc_hi.bad}};
        end_txd = {2*W{XGMII_IDLE}};
        end_txc = '1;
        for (int i = 0; i < W; i++) begin
            if (i < 32'(d_crc_hi.n)) begin
                end_txd[8*i +: 8] = d_crc_hi.data[8*i +: 8];
                end_txc[i]        = 1'b0;
            end
        end
        for (int n = 1; n <= W; n++) begin
            if (d_crc_hi.n == 5'(n)) begin
                end_txd[8*n +: 32]      = fcs;
                end_txc[n +: 4]         = 4'b0000;
                end_txd[8*(n + 4) +: 8] = XGMII_TERM;
            end
        end
    end

    logic [DATA_W-1:0] tail_txd;
    logic [W-1:0]      tail_txc;

    always_ff @(posedge clk) begin
        if (clk_en) begin
            case (d_crc_hi.kind)
                K_START: {xgmii_txc, xgmii_txd} <= {START_CTRL, START_WORD};
                K_DATA:  {xgmii_txc, xgmii_txd} <= {{W{1'b0}}, d_crc_hi.data};
                K_END: begin
                    {xgmii_txc, xgmii_txd} <= {end_txc[W-1:0], end_txd[DATA_W-1:0]};
                    {tail_txc, tail_txd}   <= {end_txc[2*W-1:W], end_txd[2*DATA_W-1:DATA_W]};
                end
                K_TAIL:  {xgmii_txc, xgmii_txd} <= {tail_txc, tail_txd};
                K_ERROR: {xgmii_txc, xgmii_txd} <= {{W{1'b1}}, {W{XGMII_ERROR}}};
                default: {xgmii_txc, xgmii_txd} <= {{W{1'b1}}, IDLE_WORD};
            endcase
        end
        if (rst) begin
            {xgmii_txc, xgmii_txd} <= {{W{1'b1}}, IDLE_WORD};
        end
    end

endmodule

`default_nettype wire
