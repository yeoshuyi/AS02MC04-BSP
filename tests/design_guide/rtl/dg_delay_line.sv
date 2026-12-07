// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Design-guide experiment: a 32-bit, DEPTH-deep delay line. RST: 0 no reset, 1 synchronous, 2 asynchronous.
// Without a reset Vivado packs it into SRL shift registers (LUTs); a reset forces one flip-flop per bit.

`default_nettype none

module dg_delay_line #(
    parameter int unsigned DEPTH = 32,
    parameter int unsigned RST   = 0
) (
    input  wire         clk,
    input  wire         rst,
    input  wire  [31:0] d,
    output logic [31:0] q
);

    logic [31:0] pipe [DEPTH];

    if (RST == 2) begin : g_async
        always_ff @(posedge clk or posedge rst) begin
            if (rst) begin
                for (int i = 0; i < DEPTH; i++) pipe[i] <= '0;
            end else begin
                pipe[0] <= d;
                for (int i = 1; i < DEPTH; i++) pipe[i] <= pipe[i - 1];
            end
        end
    end else begin : g_sync
        always_ff @(posedge clk) begin
            if (RST == 1 && rst) begin
                for (int i = 0; i < DEPTH; i++) pipe[i] <= '0;
            end else begin
                pipe[0] <= d;
                for (int i = 1; i < DEPTH; i++) pipe[i] <= pipe[i - 1];
            end
        end
    end

    assign q = pipe[DEPTH - 1];

endmodule

`default_nettype wire
