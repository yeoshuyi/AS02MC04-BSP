// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite 1-to-SLAVES address demultiplexer. Slave n owns the window
// [n * 2^WINDOW_W, (n + 1) * 2^WINDOW_W) and receives the WINDOW_W-bit offset into it. Addresses
// beyond the last window get DECERR (reads return 0).
// One write and one read are in flight at a time, which suits register blocks and JTAG masters.

`default_nettype none

module bsp_axil_demux #(
    parameter int unsigned SLAVES   = 2,
    parameter int unsigned ADDR_W   = 32,
    parameter int unsigned WINDOW_W = 16
) (
    input  wire                         clk,
    input  wire                         rst,

    input  wire  [ADDR_W-1:0]           s_axil_awaddr,
    input  wire                         s_axil_awvalid,
    output logic                        s_axil_awready,
    input  wire  [31:0]                 s_axil_wdata,
    input  wire  [3:0]                  s_axil_wstrb,
    input  wire                         s_axil_wvalid,
    output logic                        s_axil_wready,
    output logic [1:0]                  s_axil_bresp,
    output logic                        s_axil_bvalid,
    input  wire                         s_axil_bready,
    input  wire  [ADDR_W-1:0]           s_axil_araddr,
    input  wire                         s_axil_arvalid,
    output logic                        s_axil_arready,
    output logic [31:0]                 s_axil_rdata,
    output logic [1:0]                  s_axil_rresp,
    output logic                        s_axil_rvalid,
    input  wire                         s_axil_rready,

    output logic [SLAVES*WINDOW_W-1:0]  m_axil_awaddr,
    output logic [SLAVES-1:0]           m_axil_awvalid,
    input  wire  [SLAVES-1:0]           m_axil_awready,
    output logic [SLAVES*32-1:0]        m_axil_wdata,
    output logic [SLAVES*4-1:0]         m_axil_wstrb,
    output logic [SLAVES-1:0]           m_axil_wvalid,
    input  wire  [SLAVES-1:0]           m_axil_wready,
    input  wire  [SLAVES*2-1:0]         m_axil_bresp,
    input  wire  [SLAVES-1:0]           m_axil_bvalid,
    output logic [SLAVES-1:0]           m_axil_bready,
    output logic [SLAVES*WINDOW_W-1:0]  m_axil_araddr,
    output logic [SLAVES-1:0]           m_axil_arvalid,
    input  wire  [SLAVES-1:0]           m_axil_arready,
    input  wire  [SLAVES*32-1:0]        m_axil_rdata,
    input  wire  [SLAVES*2-1:0]         m_axil_rresp,
    input  wire  [SLAVES-1:0]           m_axil_rvalid,
    output logic [SLAVES-1:0]           m_axil_rready
);

    if (SLAVES < 1) begin : g_bad_slaves
        $error("bsp_axil_demux: SLAVES must be at least 1");
    end
    if (WINDOW_W < 2 || WINDOW_W >= ADDR_W) begin : g_bad_window_w
        $error("bsp_axil_demux: WINDOW_W must be at least 2 and less than ADDR_W");
    end

    localparam int unsigned SEL_W = SLAVES > 1 ? $clog2(SLAVES) : 1;
    localparam logic [1:0]  DECERR = 2'b11;

    // Window index of an address, or SLAVES when no slave owns it.
    function automatic logic [SEL_W:0] decode(input logic [ADDR_W-1:0] addr);
        logic [ADDR_W-1:0] index;
        index = addr >> WINDOW_W;
        return index < ADDR_W'(SLAVES) ? (SEL_W + 1)'(index) : (SEL_W + 1)'(SLAVES);
    endfunction

    // ------------------------------------------------------------------ write
    logic             w_busy, aw_done, w_done, w_error_resp;
    logic [SEL_W:0]   w_sel;
    wire              w_valid_sel = w_sel != (SEL_W + 1)'(SLAVES);

    always_comb begin
        m_axil_awvalid = '0;
        m_axil_wvalid  = '0;
        m_axil_bready  = '0;
        s_axil_awready = 1'b0;
        s_axil_wready  = 1'b0;
        s_axil_bvalid  = 1'b0;
        s_axil_bresp   = DECERR;
        for (int n = 0; n < SLAVES; n++) begin
            m_axil_awaddr[n*WINDOW_W +: WINDOW_W] = s_axil_awaddr[WINDOW_W-1:0];
            m_axil_wdata[n*32 +: 32]          = s_axil_wdata;
            m_axil_wstrb[n*4 +: 4]            = s_axil_wstrb;
        end
        if (w_busy && w_valid_sel) begin
            m_axil_awvalid[w_sel[SEL_W-1:0]] = s_axil_awvalid && !aw_done;
            m_axil_wvalid[w_sel[SEL_W-1:0]]  = s_axil_wvalid && !w_done;
            s_axil_awready = m_axil_awready[w_sel[SEL_W-1:0]] && !aw_done;
            s_axil_wready  = m_axil_wready[w_sel[SEL_W-1:0]] && !w_done;
            s_axil_bvalid  = m_axil_bvalid[w_sel[SEL_W-1:0]];
            s_axil_bresp   = m_axil_bresp[2*w_sel[SEL_W-1:0] +: 2];
            m_axil_bready[w_sel[SEL_W-1:0]] = s_axil_bready;
        end else if (w_busy) begin
            s_axil_awready = !aw_done;
            s_axil_wready  = !w_done;
            s_axil_bvalid  = w_error_resp;
        end
    end

    always_ff @(posedge clk) begin
        if (!w_busy) begin
            if (s_axil_awvalid) begin
                w_busy  <= 1'b1;
                w_sel   <= decode(s_axil_awaddr);
                aw_done <= 1'b0;
                w_done  <= 1'b0;
            end
        end else begin
            if (s_axil_awvalid && s_axil_awready) aw_done <= 1'b1;
            if (s_axil_wvalid && s_axil_wready) w_done <= 1'b1;
            if (s_axil_bvalid && s_axil_bready) w_busy <= 1'b0;
        end
        w_error_resp <= w_busy && !w_valid_sel && (aw_done || s_axil_awvalid) && (w_done || s_axil_wvalid)
                        && !(s_axil_bvalid && s_axil_bready);
        if (rst) begin
            w_busy       <= 1'b0;
            w_error_resp <= 1'b0;
        end
    end

    // ------------------------------------------------------------------ read
    logic             r_busy, ar_done, r_error_resp;
    logic [SEL_W:0]   r_sel;
    wire              r_valid_sel = r_sel != (SEL_W + 1)'(SLAVES);

    always_comb begin
        m_axil_arvalid = '0;
        m_axil_rready  = '0;
        s_axil_arready = 1'b0;
        s_axil_rvalid  = 1'b0;
        s_axil_rdata   = '0;
        s_axil_rresp   = DECERR;
        for (int n = 0; n < SLAVES; n++) begin
            m_axil_araddr[n*WINDOW_W +: WINDOW_W] = s_axil_araddr[WINDOW_W-1:0];
        end
        if (r_busy && r_valid_sel) begin
            m_axil_arvalid[r_sel[SEL_W-1:0]] = s_axil_arvalid && !ar_done;
            s_axil_arready = m_axil_arready[r_sel[SEL_W-1:0]] && !ar_done;
            s_axil_rvalid  = m_axil_rvalid[r_sel[SEL_W-1:0]];
            s_axil_rdata   = m_axil_rdata[32*r_sel[SEL_W-1:0] +: 32];
            s_axil_rresp   = m_axil_rresp[2*r_sel[SEL_W-1:0] +: 2];
            m_axil_rready[r_sel[SEL_W-1:0]] = s_axil_rready;
        end else if (r_busy) begin
            s_axil_arready = !ar_done;
            s_axil_rvalid  = r_error_resp;
        end
    end

    always_ff @(posedge clk) begin
        if (!r_busy) begin
            if (s_axil_arvalid) begin
                r_busy  <= 1'b1;
                r_sel   <= decode(s_axil_araddr);
                ar_done <= 1'b0;
            end
        end else begin
            if (s_axil_arvalid && s_axil_arready) ar_done <= 1'b1;
            if (s_axil_rvalid && s_axil_rready) r_busy <= 1'b0;
        end
        r_error_resp <= r_busy && !r_valid_sel && (ar_done || s_axil_arvalid) && !(s_axil_rvalid && s_axil_rready);
        if (rst) begin
            r_busy       <= 1'b0;
            r_error_resp <= 1'b0;
        end
    end

endmodule

`default_nettype wire
