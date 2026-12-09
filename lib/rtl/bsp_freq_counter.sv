// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Measures the frequency of meas_clk against ref_clk.
// A free-running counter in the meas_clk domain is Gray-coded, synchronised into ref_clk,
// and differenced once per gate of GATE_CYCLES ref_clk cycles. With a 1 s gate the result is in Hz.
// A stopped meas_clk reads as 0. Constrain the Gray bus with set_max_delay -datapath_only
// (one meas_clk period) and mark the first sync stage ASYNC_REG (done here via attribute).

`default_nettype none

module bsp_freq_counter #(
    parameter int unsigned GATE_CYCLES = 100_000_000,
    parameter int unsigned WIDTH       = 32
) (
    input  wire              ref_clk,
    input  wire              ref_rst,
    input  wire              meas_clk,
    output logic [WIDTH-1:0] count,       // meas_clk edges in the last gate window
    output logic [31:0]      updates      // increments every completed gate window
);

    if (GATE_CYCLES < 2) begin : g_bad_gate
        $error("bsp_freq_counter: GATE_CYCLES must be at least 2");
    end

    function automatic logic [WIDTH-1:0] bin2gray(input logic [WIDTH-1:0] b);
        return b ^ (b >> 1);
    endfunction

    function automatic logic [WIDTH-1:0] gray2bin(input logic [WIDTH-1:0] g);
        logic [WIDTH-1:0] b;
        b[WIDTH-1] = g[WIDTH-1];
        for (int i = WIDTH - 2; i >= 0; i--) begin
            b[i] = b[i+1] ^ g[i];
        end
        return b;
    endfunction

    // meas_clk domain: free-running Gray counter. No reset needed; only differences are used.
    logic [WIDTH-1:0] meas_bin  = '0;
    logic [WIDTH-1:0] meas_gray = '0;

    always_ff @(posedge meas_clk) begin
        meas_bin  <= meas_bin + 1'b1;
        meas_gray <= bin2gray(meas_bin);
    end

    // ref_clk domain.
    (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] gray_sync1, gray_sync2;
    logic [WIDTH-1:0] snap_bin, last_bin;
    localparam int unsigned GATE_W = GATE_CYCLES > 1 ? $clog2(GATE_CYCLES) : 1;
    localparam logic [GATE_W-1:0] GATE_LAST = GATE_W'(GATE_CYCLES - 1);
    logic [GATE_W-1:0] gate_cnt;
    logic primed;  // first gate only records a baseline

    always_ff @(posedge ref_clk) begin
        gray_sync1 <= meas_gray;
        gray_sync2 <= gray_sync1;
        snap_bin   <= gray2bin(gray_sync2);

        if (ref_rst) begin
            gate_cnt <= '0;
            last_bin <= '0;
            primed   <= 1'b0;
            count    <= '0;
            updates  <= '0;
        end else if (gate_cnt == GATE_LAST) begin
            gate_cnt <= '0;
            last_bin <= snap_bin;
            primed   <= 1'b1;
            if (primed) begin
                count   <= snap_bin - last_bin;
                updates <= updates + 1'b1;
            end
        end else begin
            gate_cnt <= gate_cnt + 1'b1;
        end
    end

endmodule

`default_nettype wire
