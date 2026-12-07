// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Design-guide experiment for register retiming: the sum of sixteen 32-bit inputs computed in one
// combinational cloud, followed by OUT_REGS plain registers. With retiming (synth_design -global_retiming on,
// or phys_opt_design -retime) Vivado may move those registers back into the adder tree; without it, the
// whole tree sits in one clock cycle.

`default_nettype none

module dg_retime #(
    parameter int unsigned OUT_REGS = 3
) (
    input  wire         clk,
    input  wire  [31:0] d [16],
    output logic [35:0] sum
);

    logic [31:0] d_r [16];
    // Kept out of SRLs: registers packed into a shift register cannot be retimed.
    (* shreg_extract = "no" *) logic [35:0] stage [OUT_REGS + 1];

    always_ff @(posedge clk) begin
        d_r <= d;
    end

    always_comb begin
        stage[0] = '0;
        for (int i = 0; i < 16; i++) stage[0] += 36'(d_r[i]);
    end

    for (genvar s = 1; s <= OUT_REGS; s++) begin : g_out
        always_ff @(posedge clk) stage[s] <= stage[s - 1];
    end

    assign sum = stage[OUT_REGS];

endmodule

`default_nettype wire
