// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Carries a counter into another clock domain through Gray code. The source counter must change by
// at most one per src_clk cycle; dst_count lags by about three dst_clk cycles. Constrain the
// crossing with set_max_delay -datapath_only (or set_bus_skew) of one src_clk period.

`default_nettype none

module bsp_cdc_gray_count #(
    parameter int unsigned WIDTH = 32
) (
    input  wire              src_clk,
    input  wire  [WIDTH-1:0] src_count,

    input  wire              dst_clk,
    output logic [WIDTH-1:0] dst_count
);

    logic [WIDTH-1:0] src_gray = '0;
    (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] dst_gray_meta = '0;
    (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] dst_gray      = '0;

    always_ff @(posedge src_clk) begin
        src_gray <= src_count ^ (src_count >> 1);
    end

    always_ff @(posedge dst_clk) begin
        logic [WIDTH-1:0] bin;
        dst_gray_meta <= src_gray;
        dst_gray      <= dst_gray_meta;
        bin[WIDTH-1] = dst_gray[WIDTH-1];
        for (int i = WIDTH - 2; i >= 0; i--) begin
            bin[i] = bin[i + 1] ^ dst_gray[i];
        end
        dst_count <= bin;
    end

endmodule

`default_nettype wire
