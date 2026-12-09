// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// BASE-R block synchronisation (after IEEE 802.3 clause 49.2.14, figure 49-14), BLOCKS headers per
// valid cycle. Unlocked: any invalid sync header slips the gearbox by one bit; 64 valid headers in a
// row lock. Locked: 16 invalid headers within a window of 64 drop the lock and slip.
// After every slip the next few cycles are ignored while the new alignment reaches this module.

`default_nettype none

module bsp_baser_block_lock #(
    parameter int unsigned BLOCKS = 1
) (
    input  wire                  clk,
    input  wire                  rst,

    input  wire  [2*BLOCKS-1:0]  header,
    input  wire                  valid,

    output logic                 slip,
    output logic                 locked
);

    if (!(BLOCKS inside {1, 2, 4})) begin : g_bad_blocks
        $error("bsp_baser_block_lock: BLOCKS must be 1, 2 or 4");
    end

    localparam int unsigned SETTLE_CYCLES = 4;

    logic [2:0] invalid_now;   // invalid headers in this cycle
    always_comb begin
        invalid_now = '0;
        for (int b = 0; b < BLOCKS; b++) begin
            if (header[2*b +: 2] == 2'b00 || header[2*b +: 2] == 2'b11) invalid_now = invalid_now + 1'b1;
        end
    end

    logic [6:0] header_cnt;    // headers seen in the current window (0..63)
    logic [4:0] invalid_cnt;   // invalid headers in the current window while locked
    logic [2:0] settle;

    wire [6:0] header_next  = header_cnt + 7'(BLOCKS);
    wire [5:0] invalid_next = 6'(invalid_cnt) + 6'(invalid_now);

    always_ff @(posedge clk) begin
        slip <= 1'b0;
        if (valid) begin
            if (settle != 3'd0) begin
                settle <= settle - 1'b1;
            end else if (!locked) begin
                if (invalid_now != '0) begin
                    slip       <= 1'b1;
                    settle     <= 3'(SETTLE_CYCLES);
                    header_cnt <= '0;
                end else if (header_next >= 7'd64) begin
                    locked      <= 1'b1;
                    header_cnt  <= '0;
                    invalid_cnt <= '0;
                end else begin
                    header_cnt <= header_next;
                end
            end else begin
                if (invalid_next >= 6'd16) begin
                    locked      <= 1'b0;
                    slip        <= 1'b1;
                    settle      <= 3'(SETTLE_CYCLES);
                    header_cnt  <= '0;
                    invalid_cnt <= '0;
                end else if (header_next >= 7'd64) begin
                    header_cnt  <= '0;
                    invalid_cnt <= '0;
                end else begin
                    header_cnt  <= header_next;
                    invalid_cnt <= 5'(invalid_next);
                end
            end
        end
        if (rst) begin
            slip        <= 1'b0;
            locked      <= 1'b0;
            header_cnt  <= '0;
            invalid_cnt <= '0;
            settle      <= '0;
        end
    end

endmodule

`default_nettype wire
