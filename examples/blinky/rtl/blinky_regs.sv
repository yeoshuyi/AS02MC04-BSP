// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite register block for the blinky / board bring-up example.
//
//   0x00 ID          RO  0x41533032 ("AS02")
//   0x04 VERSION     RO  example version, 0xMMMMmmmm
//   0x08 BUILD       RO  USR_ACCESS build timestamp
//   0x0C SCRATCH     RW
//   0x10 LED_CTRL    RW  [8:0] LED values (see top), [31] 1 = software controls LEDs
//   0x14 UPTIME_LO   RO  clk cycles since reset; reading it latches UPTIME_HI
//   0x18 UPTIME_HI   RO
//   0x1C FREQ_SFP    RO  SFP reference clock, Hz (1 s gate)
//   0x20 FREQ_PCIE   RO  PCIe reference clock, Hz (1 s gate)
//   0x24 FREQ_UPD    RO  completed gate windows
//   0x28 GPIO_IN     RO  board status inputs (see top)
//   others           RO  0
// Writes to read-only or unmapped addresses are accepted and ignored (OKAY response).

`default_nettype none

module blinky_regs #(
    parameter logic [31:0] VERSION = 32'h0001_0000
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

    input  wire  [31:0] build_id,
    input  wire  [31:0] freq_sfp,
    input  wire  [31:0] freq_pcie,
    input  wire  [31:0] freq_updates,
    input  wire  [31:0] gpio_in,
    output logic [8:0]  led_value,
    output logic        led_override
);

    localparam logic [31:0] ID = 32'h4153_3032;

    logic [31:0] scratch;
    logic [31:0] led_ctrl;
    logic [63:0] uptime;
    logic [31:0] uptime_hi_latched;

    // Only word offsets 0x00..0xFC are decoded; upper and byte-lane address bits are ignored.
    wire unused_addr_bits = &{1'b0, s_axil_awaddr[31:8], s_axil_awaddr[1:0], s_axil_araddr[31:8], s_axil_araddr[1:0]};

    assign led_value    = led_ctrl[8:0];
    assign led_override = led_ctrl[31];

    function automatic logic [31:0] apply_strb(input logic [31:0] old, input logic [31:0] data,
                                               input logic [3:0] strb);
        logic [31:0] res;
        for (int i = 0; i < 4; i++) begin
            res[8*i +: 8] = strb[i] ? data[8*i +: 8] : old[8*i +: 8];
        end
        return res;
    endfunction

    // Write channel: take address and data together, one outstanding response.
    wire do_write = s_axil_awvalid && s_axil_wvalid && !s_axil_bvalid;
    assign s_axil_awready = do_write;
    assign s_axil_wready  = do_write;
    assign s_axil_bresp   = 2'b00;

    // Read channel: one outstanding response.
    assign s_axil_arready = !s_axil_rvalid;
    assign s_axil_rresp   = 2'b00;

    always_ff @(posedge clk) begin
        uptime <= uptime + 1'b1;

        if (s_axil_bvalid && s_axil_bready) begin
            s_axil_bvalid <= 1'b0;
        end
        if (do_write) begin
            s_axil_bvalid <= 1'b1;
            case (s_axil_awaddr[7:2])
                6'h03: scratch  <= apply_strb(scratch, s_axil_wdata, s_axil_wstrb);
                6'h04: led_ctrl <= apply_strb(led_ctrl, s_axil_wdata, s_axil_wstrb);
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
                6'h02: s_axil_rdata <= build_id;
                6'h03: s_axil_rdata <= scratch;
                6'h04: s_axil_rdata <= led_ctrl;
                6'h05: begin
                    s_axil_rdata      <= uptime[31:0];
                    uptime_hi_latched <= uptime[63:32];
                end
                6'h06: s_axil_rdata <= uptime_hi_latched;
                6'h07: s_axil_rdata <= freq_sfp;
                6'h08: s_axil_rdata <= freq_pcie;
                6'h09: s_axil_rdata <= freq_updates;
                6'h0A: s_axil_rdata <= gpio_in;
                default: s_axil_rdata <= '0;
            endcase
        end

        if (rst) begin
            s_axil_bvalid     <= 1'b0;
            s_axil_rvalid     <= 1'b0;
            s_axil_rdata      <= '0;
            scratch           <= '0;
            led_ctrl          <= '0;
            uptime            <= '0;
            uptime_hi_latched <= '0;
        end
    end

endmodule

`default_nettype wire
