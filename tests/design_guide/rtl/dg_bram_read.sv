// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Design-guide experiment: 4096 x 72 block RAM read with OUT_REGS output registers.
// RST applies to the output registers only: 0 none, 1 synchronous, 2 asynchronous. Block RAM output
// registers have a synchronous reset, so only RST 0 and 1 can be absorbed into the RAMB36E2 (DOB_REG).

`default_nettype none

module dg_bram_read #(
    parameter int unsigned OUT_REGS = 2,
    parameter int unsigned RST      = 0
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         we,
    input  wire  [11:0] waddr,
    input  wire  [71:0] wdata,
    input  wire  [11:0] raddr,
    output logic [71:0] rdata
);

    (* ram_style = "block" *) logic [71:0] mem [4096];
    logic [71:0] stage [OUT_REGS + 1];
    logic [11:0] raddr_r;

    // The read address is registered so the experiment measures the RAM, not the input port.
    always_ff @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        raddr_r  <= raddr;
        stage[0] <= mem[raddr_r];
    end

    for (genvar s = 1; s <= OUT_REGS; s++) begin : g_out
        if (RST == 2) begin : g_async
            always_ff @(posedge clk or posedge rst) begin
                if (rst) stage[s] <= '0;
                else     stage[s] <= stage[s - 1];
            end
        end else begin : g_sync
            always_ff @(posedge clk) begin
                if (RST == 1 && rst) stage[s] <= '0;
                else                 stage[s] <= stage[s - 1];
            end
        end
    end

    assign rdata = stage[OUT_REGS];

endmodule

`default_nettype wire
