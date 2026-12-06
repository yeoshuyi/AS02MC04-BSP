// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite register block for the PCIe DMA example (BAR 1, offset 0x0000).
//   0x00 ID          RO  0x41533032 ("AS02")
//   0x04 VERSION     RO  VERSION parameter
//   0x08 EXAMPLE     RO  0x50444D41 ("PDMA")
//   0x0C SCRATCH     RW
//   0x10 LED         RW  [3:0] led (1 = on)
//   0x14 STATUS      RO  [0] PCIe link up, [1] MSI enabled
//   0x18 CYCLES      RO  free-running count of the 250 MHz AXI clock, for host-side timing

`default_nettype none

module pcie_dma_regs #(
    parameter logic [31:0] VERSION = 32'h0001_0000
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [11:0] s_axil_awaddr,
    input  wire         s_axil_awvalid,
    output logic        s_axil_awready,
    input  wire  [31:0] s_axil_wdata,
    input  wire  [3:0]  s_axil_wstrb,
    input  wire         s_axil_wvalid,
    output logic        s_axil_wready,
    output logic [1:0]  s_axil_bresp,
    output logic        s_axil_bvalid,
    input  wire         s_axil_bready,
    input  wire  [11:0] s_axil_araddr,
    input  wire         s_axil_arvalid,
    output logic        s_axil_arready,
    output logic [31:0] s_axil_rdata,
    output logic [1:0]  s_axil_rresp,
    output logic        s_axil_rvalid,
    input  wire         s_axil_rready,

    output logic [3:0]  led,
    input  wire  [1:0]  status
);

    localparam logic [31:0] ID      = 32'h4153_3032;
    localparam logic [31:0] EXAMPLE = 32'h5044_4D41;

    logic [31:0] scratch;
    logic [31:0] cycles;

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
        cycles <= cycles + 1'b1;

        if (s_axil_bvalid && s_axil_bready) begin
            s_axil_bvalid <= 1'b0;
        end
        if (do_write) begin
            s_axil_bvalid <= 1'b1;
            case (s_axil_awaddr[11:2])
                10'h003: scratch <= apply_strb(scratch, s_axil_wdata, s_axil_wstrb);
                10'h004: if (s_axil_wstrb[0]) led <= s_axil_wdata[3:0];
                default: ;
            endcase
        end

        if (s_axil_rvalid && s_axil_rready) begin
            s_axil_rvalid <= 1'b0;
        end
        if (s_axil_arvalid && s_axil_arready) begin
            s_axil_rvalid <= 1'b1;
            case (s_axil_araddr[11:2])
                10'h000: s_axil_rdata <= ID;
                10'h001: s_axil_rdata <= VERSION;
                10'h002: s_axil_rdata <= EXAMPLE;
                10'h003: s_axil_rdata <= scratch;
                10'h004: s_axil_rdata <= 32'(led);
                10'h005: s_axil_rdata <= 32'(status);
                10'h006: s_axil_rdata <= cycles;
                default: s_axil_rdata <= '0;
            endcase
        end

        if (rst) begin
            s_axil_bvalid <= 1'b0;
            s_axil_rvalid <= 1'b0;
            s_axil_rdata  <= '0;
            scratch       <= '0;
            led           <= '0;
            cycles        <= '0;
        end
    end

endmodule

`default_nettype wire
