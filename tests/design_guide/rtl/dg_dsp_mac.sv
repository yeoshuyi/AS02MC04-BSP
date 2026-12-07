// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Design-guide experiment: 27 x 18 signed multiply-accumulate with STAGES pipeline registers
// (0..4: input, multiplier, then the accumulator). RST: 0 none, 1 synchronous, 2 asynchronous.
// DSP48E2 registers have synchronous resets only, so asynchronous resets keep them in the fabric.

`default_nettype none

module dg_dsp_mac #(
    parameter int unsigned STAGES = 3,
    parameter int unsigned RST    = 0
) (
    input  wire                clk,
    input  wire                rst,
    input  wire  signed [26:0] a,
    input  wire  signed [17:0] b,
    output logic signed [47:0] acc
);

    logic signed [26:0] a_r;
    logic signed [17:0] b_r;
    logic signed [44:0] m_r;
    logic signed [44:0] m;
    logic signed [26:0] a_in;
    logic signed [17:0] b_in;

    // Stage 1: input registers, stage 2: multiplier register, stage 3: accumulator (always present).
    assign a_in = STAGES >= 1 ? a_r : a;
    assign b_in = STAGES >= 1 ? b_r : b;
    assign m    = STAGES >= 2 ? m_r : a_in * b_in;

    if (RST == 2) begin : g_async
        always_ff @(posedge clk or posedge rst) begin
            if (rst) begin
                a_r <= '0; b_r <= '0; m_r <= '0; acc <= '0;
            end else begin
                a_r <= a; b_r <= b; m_r <= a_in * b_in; acc <= acc + 48'(m);
            end
        end
    end else begin : g_sync
        always_ff @(posedge clk) begin
            if (RST == 1 && rst) begin
                a_r <= '0; b_r <= '0; m_r <= '0; acc <= '0;
            end else begin
                a_r <= a; b_r <= b; m_r <= a_in * b_in; acc <= acc + 48'(m);
            end
        end
    end

endmodule

`default_nettype wire
