// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite register block for the SFP Ethernet example. Port p = 0 (SFP0) or 1 (SFP1).
//
//   0x00 ID          RO  0x41533032 ("AS02")
//   0x04 VERSION     RO  example version, 0xMMMMmmmm
//   0x08 EXAMPLE     RO  EXAMPLE parameter: 0x45313047 ("E10G") or 0x45323547 ("E25G")
//   0x0C SCRATCH     RW
//   0x10 CTRL        RW  [p]       frame generator enable
//                        [6:4]     SFP0 transceiver LOOPBACK (0 normal, 2 near-end PMA, 4 far-end PMA)
//                        [10:8]    SFP1 transceiver LOOPBACK
//                        [13:12]   TX polarity invert per port, [15:14] RX polarity invert per port
//                        [31]      transceiver reset (hold high, then release)
//   0x14 FRAME_LEN   RW  [13:0] generated frame length in bytes, FCS excluded (60..9000, default 1514).
//                        Change it only while the generators are disabled.
//   0x18 STATUS      RO  [0] QPLL0 lock, [1] TX reset done, [2] RX reset done,
//                        [5:4] block lock per port, [9:8] transceiver power good per port,
//                        [13:12] module absent, [15:14] loss of signal, [17:16] TX fault
//   0x20 + 0x10*p    RO  TX_FRAMES   frames sent by the generator
//   0x24 + 0x10*p    RO  RX_OK       good frames received
//   0x28 + 0x10*p    RO  RX_BAD      frames with a bad FCS, error characters or wrong content
//   0x2C + 0x10*p    RO  RX_SEQ_ERR  good frames out of sequence (lost frames)
// Only address bits [7:2] are decoded, so the map repeats every 256 bytes.
// Counters run freely from reset; take differences. Reserved CTRL bits and unmapped addresses read 0;
// writes to them are ignored.

`default_nettype none

module eth_sfp_regs #(
    parameter logic [31:0] VERSION = 32'h0001_0000,
    parameter logic [31:0] EXAMPLE = 32'h4531_3047
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [31:0] s_axil_awaddr,
    input  wire         s_axil_awvalid,
    output logic        s_axil_awready,
    input  wire  [31:0] s_axil_wdata,
    input  wire  [3:0]  s_axil_wstrb,
    input  wire         s_axil_wvalid,
    output logic        s_axil_wready,
    output logic [1:0]  s_axil_bresp,
    output logic        s_axil_bvalid,
    input  wire         s_axil_bready,
    input  wire  [31:0] s_axil_araddr,
    input  wire         s_axil_arvalid,
    output logic        s_axil_arready,
    output logic [31:0] s_axil_rdata,
    output logic [1:0]  s_axil_rresp,
    output logic        s_axil_rvalid,
    input  wire         s_axil_rready,

    output logic [1:0]  gen_enable,
    output logic [2:0]  gt_loopback    [2],
    output logic [1:0]  gt_tx_polarity,
    output logic [1:0]  gt_rx_polarity,
    output logic        gt_reset,
    output logic [13:0] frame_len,
    input  wire  [31:0] status,
    input  wire  [31:0] tx_frames  [2],
    input  wire  [31:0] rx_ok      [2],
    input  wire  [31:0] rx_bad     [2],
    input  wire  [31:0] rx_seq_err [2]
);

    localparam logic [31:0] ID      = 32'h4153_3032;

    localparam logic [31:0] CTRL_MASK = 32'h8000_F773;

    logic [31:0] scratch;
    logic [31:0] ctrl;

    assign gen_enable     = ctrl[1:0];
    assign gt_loopback[0] = ctrl[6:4];
    assign gt_loopback[1] = ctrl[10:8];
    assign gt_tx_polarity = ctrl[13:12];
    assign gt_rx_polarity = ctrl[15:14];
    assign gt_reset       = ctrl[31];

    function automatic logic [31:0] apply_strb(input logic [31:0] old, input logic [31:0] data,
                                               input logic [3:0] strb);
        logic [31:0] res;
        for (int i = 0; i < 4; i++) begin
            res[8*i +: 8] = strb[i] ? data[8*i +: 8] : old[8*i +: 8];
        end
        return res;
    endfunction

    wire do_write = s_axil_awvalid && s_axil_wvalid && !s_axil_bvalid;
    assign s_axil_awready = do_write;
    assign s_axil_wready  = do_write;
    assign s_axil_bresp   = 2'b00;
    assign s_axil_arready = !s_axil_rvalid;
    assign s_axil_rresp   = 2'b00;

    always_ff @(posedge clk) begin
        if (s_axil_bvalid && s_axil_bready) begin
            s_axil_bvalid <= 1'b0;
        end
        if (do_write) begin
            s_axil_bvalid <= 1'b1;
            case (s_axil_awaddr[7:2])
                6'h03: scratch   <= apply_strb(scratch, s_axil_wdata, s_axil_wstrb);
                6'h04: ctrl      <= apply_strb(ctrl, s_axil_wdata, s_axil_wstrb) & CTRL_MASK;
                6'h05: frame_len <= 14'(apply_strb(32'(frame_len), s_axil_wdata, s_axil_wstrb));
                default: ;
            endcase
        end

        if (s_axil_rvalid && s_axil_rready) begin
            s_axil_rvalid <= 1'b0;
        end
        if (s_axil_arvalid && s_axil_arready) begin
            s_axil_rvalid <= 1'b1;
            case (s_axil_araddr[7:2])
                6'h00: s_axil_rdata <= ID;
                6'h01: s_axil_rdata <= VERSION;
                6'h02: s_axil_rdata <= EXAMPLE;
                6'h03: s_axil_rdata <= scratch;
                6'h04: s_axil_rdata <= ctrl;
                6'h05: s_axil_rdata <= 32'(frame_len);
                6'h06: s_axil_rdata <= status;
                6'h08: s_axil_rdata <= tx_frames[0];
                6'h09: s_axil_rdata <= rx_ok[0];
                6'h0A: s_axil_rdata <= rx_bad[0];
                6'h0B: s_axil_rdata <= rx_seq_err[0];
                6'h0C: s_axil_rdata <= tx_frames[1];
                6'h0D: s_axil_rdata <= rx_ok[1];
                6'h0E: s_axil_rdata <= rx_bad[1];
                6'h0F: s_axil_rdata <= rx_seq_err[1];
                default: s_axil_rdata <= '0;
            endcase
        end

        if (rst) begin
            s_axil_bvalid <= 1'b0;
            s_axil_rvalid <= 1'b0;
            s_axil_rdata  <= '0;
            scratch       <= '0;
            ctrl          <= '0;
            frame_len     <= 14'd1514;
        end
    end

endmodule

`default_nettype wire
