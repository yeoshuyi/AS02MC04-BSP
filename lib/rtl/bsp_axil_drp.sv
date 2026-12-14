// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite to DRP (dynamic reconfiguration port) bridge, for SYSMONE4, transceivers and clocking
// primitives. DRP register n is at byte address 4*n (higher address bits are ignored); data is the
// low 16 bits of each word.
// One access at a time. If DRDY does not arrive within TIMEOUT cycles the access ends with SLVERR.
// The port may still answer later, and it must not see DEN again before it does (UG580), so after a
// timeout new accesses wait until that late DRDY arrives (and is discarded) or another TIMEOUT passes.

`default_nettype none

module bsp_axil_drp #(
    parameter int unsigned DRP_ADDR_W = 8,
    parameter int unsigned ADDR_W     = DRP_ADDR_W + 2,   // AXI address width, at least DRP_ADDR_W + 2
    parameter int unsigned TIMEOUT    = 1024
) (
    input  wire                   clk,
    input  wire                   rst,

    input  wire  [ADDR_W-1:0]     s_axil_awaddr,
    input  wire                   s_axil_awvalid,
    output logic                  s_axil_awready,
    input  wire  [31:0]           s_axil_wdata,
    input  wire  [3:0]            s_axil_wstrb,
    input  wire                   s_axil_wvalid,
    output logic                  s_axil_wready,
    output logic [1:0]            s_axil_bresp,
    output logic                  s_axil_bvalid,
    input  wire                   s_axil_bready,
    input  wire  [ADDR_W-1:0]     s_axil_araddr,
    input  wire                   s_axil_arvalid,
    output logic                  s_axil_arready,
    output logic [31:0]           s_axil_rdata,
    output logic [1:0]            s_axil_rresp,
    output logic                  s_axil_rvalid,
    input  wire                   s_axil_rready,

    output logic                  drp_en,
    output logic                  drp_we,
    output logic [DRP_ADDR_W-1:0] drp_addr,
    output logic [15:0]           drp_di,
    input  wire  [15:0]           drp_do,
    input  wire                   drp_rdy
);

    if (DRP_ADDR_W < 1 || ADDR_W < DRP_ADDR_W + 2) begin : g_bad_addr_w
        $error("bsp_axil_drp: ADDR_W must be at least DRP_ADDR_W + 2");
    end
    if (TIMEOUT < 2) begin : g_bad_timeout
        $error("bsp_axil_drp: TIMEOUT must be at least 2");
    end

    localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;

    logic                       busy, draining, is_write;
    logic [$clog2(TIMEOUT)-1:0] timer;

    // A write needs both halves of the 16-bit DRP word; partial writes are refused.
    wire write_ok = s_axil_wstrb[1:0] == 2'b11;

    // Writes take priority when both channels are ready in the same cycle.
    wire idle        = !busy && !draining && !s_axil_bvalid && !s_axil_rvalid;
    wire start_write = idle && s_axil_awvalid && s_axil_wvalid;
    wire start_read  = idle && !start_write && s_axil_arvalid;

    assign s_axil_awready = start_write;
    assign s_axil_wready  = start_write;
    assign s_axil_arready = start_read;

    always_ff @(posedge clk) begin
        drp_en <= 1'b0;
        drp_we <= 1'b0;
        if (s_axil_bvalid && s_axil_bready) s_axil_bvalid <= 1'b0;
        if (s_axil_rvalid && s_axil_rready) s_axil_rvalid <= 1'b0;

        if (start_write) begin
            drp_addr <= s_axil_awaddr[DRP_ADDR_W+1:2];
            drp_di   <= s_axil_wdata[15:0];
            is_write <= 1'b1;
            if (write_ok) begin
                drp_en <= 1'b1;
                drp_we <= 1'b1;
                busy   <= 1'b1;
                timer  <= '0;
            end else begin
                s_axil_bvalid <= 1'b1;
                s_axil_bresp  <= SLVERR;
            end
        end else if (start_read) begin
            drp_addr <= s_axil_araddr[DRP_ADDR_W+1:2];
            drp_en   <= 1'b1;
            is_write <= 1'b0;
            busy     <= 1'b1;
            timer    <= '0;
        end else if (busy) begin
            timer <= timer + 1'b1;
            if (drp_rdy || timer == $bits(timer)'(TIMEOUT - 1)) begin
                busy     <= 1'b0;
                draining <= !drp_rdy;
                timer    <= '0;
                if (is_write) begin
                    s_axil_bvalid <= 1'b1;
                    s_axil_bresp  <= drp_rdy ? OKAY : SLVERR;
                end else begin
                    s_axil_rvalid <= 1'b1;
                    s_axil_rresp  <= drp_rdy ? OKAY : SLVERR;
                    s_axil_rdata  <= {16'd0, drp_do};
                end
            end
        end else if (draining) begin
            timer <= timer + 1'b1;
            if (drp_rdy || timer == $bits(timer)'(TIMEOUT - 1)) draining <= 1'b0;
        end

        if (rst) begin
            busy          <= 1'b0;
            draining      <= 1'b0;
            drp_en        <= 1'b0;
            drp_we        <= 1'b0;
            s_axil_bvalid <= 1'b0;
            s_axil_rvalid <= 1'b0;
        end
    end

endmodule

`default_nettype wire
