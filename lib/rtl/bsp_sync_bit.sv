// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Multi-flop synchroniser for single-bit, slowly changing signals crossing into clk.

`default_nettype none

module bsp_sync_bit #(
    parameter int unsigned STAGES = 2,
    parameter logic        INIT   = 1'b0
) (
    input  wire  clk,
    input  wire  d,
    output logic q
);

    (* ASYNC_REG = "TRUE" *) logic [STAGES-1:0] sync_q = {STAGES{INIT}};

    always_ff @(posedge clk) begin
        sync_q <= {sync_q[STAGES-2:0], d};
    end

    assign q = sync_q[STAGES-1];

endmodule

`default_nettype wire
