// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4 memory-mapped RAM slave (block RAM or UltraRAM), for JTAG/PCIe masters and testbenches.
// * INCR, FIXED and WRAP bursts up to 256 beats; narrow transfers (AxSIZE < data width) supported
// * byte strobes; OKAY responses; IDs are echoed
// * one read and one write burst in flight (independent channels, true dual-port RAM)
// * the address is taken modulo the RAM size, so the RAM appears at every BYTES-aligned window
// Read beats take two cycles each (registered RAM read). That is more than enough for JTAG or
// register access, but not a streaming-bandwidth design.

`default_nettype none

module bsp_axi4_ram #(
    parameter int unsigned DATA_W = 32,
    parameter int unsigned ADDR_W = 32,
    parameter int unsigned ID_W   = 1,
    parameter int unsigned BYTES  = 65536,     // power of two
    parameter string       RAM_STYLE = "block" // "block" or "ultra" (UltraScale+ UltraRAM)
) (
    input  wire                 clk,
    input  wire                 rst,

    input  wire  [ID_W-1:0]     s_axi_awid,
    input  wire  [ADDR_W-1:0]   s_axi_awaddr,
    input  wire  [7:0]          s_axi_awlen,
    input  wire  [2:0]          s_axi_awsize,
    input  wire  [1:0]          s_axi_awburst,
    input  wire                 s_axi_awvalid,
    output logic                s_axi_awready,
    input  wire  [DATA_W-1:0]   s_axi_wdata,
    input  wire  [DATA_W/8-1:0] s_axi_wstrb,
    input  wire                 s_axi_wlast,
    input  wire                 s_axi_wvalid,
    output logic                s_axi_wready,
    output logic [ID_W-1:0]     s_axi_bid,
    output logic [1:0]          s_axi_bresp,
    output logic                s_axi_bvalid,
    input  wire                 s_axi_bready,

    input  wire  [ID_W-1:0]     s_axi_arid,
    input  wire  [ADDR_W-1:0]   s_axi_araddr,
    input  wire  [7:0]          s_axi_arlen,
    input  wire  [2:0]          s_axi_arsize,
    input  wire  [1:0]          s_axi_arburst,
    input  wire                 s_axi_arvalid,
    output logic                s_axi_arready,
    output logic [ID_W-1:0]     s_axi_rid,
    output logic [DATA_W-1:0]   s_axi_rdata,
    output logic [1:0]          s_axi_rresp,
    output logic                s_axi_rlast,
    output logic                s_axi_rvalid,
    input  wire                 s_axi_rready
);

    if (!(DATA_W inside {8, 16, 32, 64, 128, 256, 512, 1024})) begin : g_bad_data_w
        $error("bsp_axi4_ram: DATA_W must be a power of two from 8 to 1024");
    end
    if ((BYTES & (BYTES - 1)) != 0 || BYTES < DATA_W / 4) begin : g_bad_bytes
        $error("bsp_axi4_ram: BYTES must be a power of two of at least two data words");
    end
    if (ADDR_W < $clog2(BYTES)) begin : g_bad_addr_w
        $error("bsp_axi4_ram: ADDR_W must cover BYTES");
    end
    if (RAM_STYLE != "block" && RAM_STYLE != "ultra") begin : g_bad_ram_style
        $error("bsp_axi4_ram: RAM_STYLE must be \"block\" or \"ultra\"");
    end

    localparam int unsigned STRB_W = DATA_W / 8;
    localparam int unsigned WORDS  = BYTES / STRB_W;
    localparam int unsigned WORD_W = $clog2(WORDS);
    localparam int unsigned LSB    = $clog2(STRB_W);
    localparam logic [1:0]  FIXED  = 2'b00;
    localparam logic [1:0]  WRAP   = 2'b10;

    // Address of the next beat (AXI4 spec A3.4.1). Only the low ADDR_W bits are kept.
    function automatic logic [ADDR_W-1:0] next_addr(input logic [ADDR_W-1:0] addr, input logic [2:0] size,
                                                   input logic [1:0] burst, input logic [7:0] len);
        logic [ADDR_W-1:0] step, aligned, incr, wrap_bytes, wrap_mask;
        step    = ADDR_W'(1) << size;
        aligned = addr & ~(step - 1'b1);
        incr    = aligned + step;
        if (burst == FIXED) begin
            return addr;
        end
        if (burst == WRAP) begin
            wrap_bytes = step * (ADDR_W'(len) + 1'b1);   // len is 1, 3, 7 or 15 for WRAP
            wrap_mask  = wrap_bytes - 1'b1;
            return (addr & ~wrap_mask) | (incr & wrap_mask);
        end
        return incr;
    endfunction

    // ------------------------------------------------------------------ write channel
    typedef enum logic [1:0] {W_IDLE, W_DATA, W_RESP} wstate_t;
    wstate_t           wstate;
    logic [ADDR_W-1:0] waddr;
    logic [2:0]        wsize;
    logic [1:0]        wburst;
    logic [7:0]        wlen;

    assign s_axi_awready = wstate == W_IDLE;
    assign s_axi_wready  = wstate == W_DATA;
    assign s_axi_bvalid  = wstate == W_RESP;
    assign s_axi_bresp   = 2'b00;

    wire [WORD_W-1:0] wword = waddr[LSB +: WORD_W];

    always_ff @(posedge clk) begin
        case (wstate)
            W_IDLE: if (s_axi_awvalid) begin
                waddr     <= s_axi_awaddr;
                wsize     <= s_axi_awsize;
                wburst    <= s_axi_awburst;
                wlen      <= s_axi_awlen;
                s_axi_bid <= s_axi_awid;
                wstate    <= W_DATA;
            end
            W_DATA: if (s_axi_wvalid) begin
                waddr <= next_addr(waddr, wsize, wburst, wlen);
                if (s_axi_wlast) wstate <= W_RESP;
            end
            W_RESP: if (s_axi_bready) wstate <= W_IDLE;
            default: wstate <= W_IDLE;
        endcase
        if (rst) wstate <= W_IDLE;
    end

    // ------------------------------------------------------------------ read channel
    // R_ADDR: present the beat address to the RAM; R_DATA: data valid, wait for rready.
    typedef enum logic [1:0] {R_IDLE, R_ADDR, R_DATA} rstate_t;
    rstate_t           rstate;
    logic [ADDR_W-1:0] raddr;
    logic [2:0]        rsize;
    logic [1:0]        rburst;
    logic [7:0]        rlen, rbeats;

    assign s_axi_arready = rstate == R_IDLE;
    assign s_axi_rvalid  = rstate == R_DATA;
    assign s_axi_rresp   = 2'b00;
    assign s_axi_rlast   = rbeats == rlen;

    always_ff @(posedge clk) begin
        case (rstate)
            R_IDLE: if (s_axi_arvalid) begin
                raddr     <= s_axi_araddr;
                rsize     <= s_axi_arsize;
                rburst    <= s_axi_arburst;
                rlen      <= s_axi_arlen;
                rbeats    <= '0;
                s_axi_rid <= s_axi_arid;
                rstate    <= R_ADDR;
            end
            R_ADDR: rstate <= R_DATA;
            R_DATA: if (s_axi_rready) begin
                if (s_axi_rlast) begin
                    rstate <= R_IDLE;
                end else begin
                    raddr  <= next_addr(raddr, rsize, rburst, rlen);
                    rbeats <= rbeats + 1'b1;
                    rstate <= R_ADDR;
                end
            end
            default: rstate <= R_IDLE;
        endcase
        if (rst) rstate <= R_IDLE;
    end

    // ------------------------------------------------------------------ memory
    // One write port and one registered read port. The style is a literal attribute in each branch,
    // because synthesis tools do not accept a parameter there.
    wire              mem_we = s_axi_wvalid && s_axi_wready;
    wire              mem_re = rstate == R_ADDR;
    wire [WORD_W-1:0] rword  = raddr[LSB +: WORD_W];

    if (RAM_STYLE == "ultra") begin : g_ultra
        (* ram_style = "ultra" *) logic [DATA_W-1:0] mem [WORDS];
        always_ff @(posedge clk) begin
            for (int b = 0; b < STRB_W; b++) begin
                if (mem_we && s_axi_wstrb[b]) mem[wword][8*b +: 8] <= s_axi_wdata[8*b +: 8];
            end
        end
        always_ff @(posedge clk) begin
            if (mem_re) s_axi_rdata <= mem[rword];
        end
    end else begin : g_block
        (* ram_style = "block" *) logic [DATA_W-1:0] mem [WORDS];
        always_ff @(posedge clk) begin
            for (int b = 0; b < STRB_W; b++) begin
                if (mem_we && s_axi_wstrb[b]) mem[wword][8*b +: 8] <= s_axi_wdata[8*b +: 8];
            end
        end
        always_ff @(posedge clk) begin
            if (mem_re) s_axi_rdata <= mem[rword];
        end
    end

endmodule

`default_nettype wire
