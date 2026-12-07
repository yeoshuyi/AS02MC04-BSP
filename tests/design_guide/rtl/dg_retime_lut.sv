// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Design-guide experiment for register retiming on LUT-only logic: ROUNDS of a 64-bit rotate/XOR/AND
// mixing function (no carry chains) computed in one combinational cloud, followed by OUT_REGS registers
// that retiming may move back into the cloud.

`default_nettype none

module dg_retime_lut #(
    parameter int unsigned ROUNDS   = 8,
    parameter int unsigned OUT_REGS = 3
) (
    input  wire         clk,
    input  wire  [63:0] d,
    output logic [63:0] q
);

    logic [63:0] d_r;
    // Kept out of SRLs: registers packed into a shift register cannot be retimed.
    (* shreg_extract = "no" *) logic [63:0] stage [OUT_REGS + 1];

    always_ff @(posedge clk) begin
        d_r <= d;
    end

    always_comb begin
        logic [63:0] x;
        x = d_r;
        for (int r = 0; r < ROUNDS; r++) begin
            x = {x[62:0], x[63]} ^ (x & {x[56:0], x[63:57]}) ^ {x[50:0], x[63:51]};
        end
        stage[0] = x;
    end

    for (genvar s = 1; s <= OUT_REGS; s++) begin : g_out
        always_ff @(posedge clk) stage[s] <= stage[s - 1];
    end

    assign q = stage[OUT_REGS];

endmodule

`default_nettype wire
