// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AS02MC04 bring-up design: LEDs, clock frequency checks and bank-voltage monitoring.
//
// * led_hb blinks (~0.75 Hz); led[3:0] run a scanning pattern; led_g on, led_r off;
//   sfp_led[n] lights while a module is present in SFP cage n.
// * The SFP (156.25 MHz) and PCIe (100 MHz) reference clocks are counted against the
//   100 MHz system clock and exposed over JTAG through a JTAG-to-AXI4-Lite master.
// * SYSMONE4 VUSER0/1 monitor VCCO of HD banks 86 and 87 (all LEDs, SFP sideband, I2C), readable
//   from the Vivado hardware manager, to confirm the I/O standard. Only one VCCO per SYSMON quadrant
//   can be monitored (DRC AVAL-208), and HP bank 67 is known to be 1.8 V (it carries the LVDS clock).
// * No PCIe core: the GT receivers stay unpowered, so a host sees an empty slot.

`default_nettype none

module as02mc04_blinky (
    input  wire        clk_100m_p,
    input  wire        clk_100m_n,
    input  wire        sfp_refclk_p,
    input  wire        sfp_refclk_n,
    input  wire        pcie_refclk_p,
    input  wire        pcie_refclk_n,

    output logic [3:0] led,
    output logic       led_r,
    output logic       led_g,
    output logic       led_hb,
    output logic [1:0] sfp_led,

    input  wire        btn_reset,
    input  wire        pcie_perst_n,
    input  wire  [1:0] sfp_mod_abs,
    input  wire  [1:0] sfp_los,
    input  wire  [1:0] sfp_tx_fault
);

    // ------------------------------------------------------------------ clocks and reset
    wire clk_100m_ibuf, clk;
    IBUFDS ibufds_sys (.I(clk_100m_p), .IB(clk_100m_n), .O(clk_100m_ibuf));
    BUFG   bufg_sys   (.I(clk_100m_ibuf), .O(clk));

    logic [15:0] por_sr = '1;
    logic        rst;
    always_ff @(posedge clk) begin
        por_sr <= {por_sr[14:0], 1'b0};
    end
    assign rst = por_sr[15];

    // GT reference clocks: ODIV2 = O (REFCLK_HROW_CK_SEL 00) into the fabric through BUFG_GT.
    wire sfp_ref_odiv2, sfp_ref_clk, pcie_ref_odiv2, pcie_ref_clk;
    wire sfp_ref_o_unused, pcie_ref_o_unused;

    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) ibufds_sfp_ref (
        .I(sfp_refclk_p), .IB(sfp_refclk_n), .CEB(1'b0), .O(sfp_ref_o_unused), .ODIV2(sfp_ref_odiv2)
    );
    BUFG_GT bufg_gt_sfp_ref (
        .I(sfp_ref_odiv2), .CE(1'b1), .CEMASK(1'b0), .CLR(1'b0), .CLRMASK(1'b0), .DIV(3'd0), .O(sfp_ref_clk)
    );

    IBUFDS_GTE4 #(.REFCLK_HROW_CK_SEL(2'b00)) ibufds_pcie_ref (
        .I(pcie_refclk_p), .IB(pcie_refclk_n), .CEB(1'b0), .O(pcie_ref_o_unused), .ODIV2(pcie_ref_odiv2)
    );
    BUFG_GT bufg_gt_pcie_ref (
        .I(pcie_ref_odiv2), .CE(1'b1), .CEMASK(1'b0), .CLR(1'b0), .CLRMASK(1'b0), .DIV(3'd0), .O(pcie_ref_clk)
    );

    // ------------------------------------------------------------------ measurements
    logic [31:0] freq_sfp, freq_pcie, upd_sfp, upd_pcie;

    bsp_freq_counter #(.GATE_CYCLES(100_000_000)) freq_sfp_i (
        .ref_clk(clk), .ref_rst(rst), .meas_clk(sfp_ref_clk), .count(freq_sfp), .updates(upd_sfp)
    );
    bsp_freq_counter #(.GATE_CYCLES(100_000_000)) freq_pcie_i (
        .ref_clk(clk), .ref_rst(rst), .meas_clk(pcie_ref_clk), .count(freq_pcie), .updates(upd_pcie)
    );

    wire [31:0] build_id;
    wire        usr_cfgclk_unused, usr_datavalid_unused;
    USR_ACCESSE2 usr_access_i (.CFGCLK(usr_cfgclk_unused), .DATA(build_id), .DATAVALID(usr_datavalid_unused));

    // Board inputs: [0] btn_reset, [1] pcie_perst_n, [3:2] sfp_mod_abs, [5:4] sfp_los, [7:6] sfp_tx_fault
    logic [7:0] gpio_raw, gpio_sync;
    assign gpio_raw = {sfp_tx_fault, sfp_los, sfp_mod_abs, pcie_perst_n, btn_reset};
    for (genvar i = 0; i < 8; i++) begin : g_sync
        bsp_sync_bit sync_i (.clk(clk), .d(gpio_raw[i]), .q(gpio_sync[i]));
    end

    // SYSMON: bank VCCO monitoring. DONT_TOUCH because no outputs are used and it would be optimised away.
    // INIT_41: continuous sequence mode. INIT_42: DCLK/32 ADC clock.
    // INIT_46: include VUSER0..1 in the sequence. INIT_48: calibration, temperature, VCCINT, VCCAUX, VCCBRAM.
    wire [15:0] sysmon_do_unused, sysmon_alm_unused, sysmon_adc_unused;
    wire [5:0]  sysmon_ch_unused;
    wire [4:0]  sysmon_mux_unused;
    wire        sysmon_drdy_unused, sysmon_eoc_unused, sysmon_eos_unused, sysmon_busy_unused, sysmon_ot_unused;
    wire        sysmon_jb_unused, sysmon_jl_unused, sysmon_jm_unused;
    wire        sysmon_sclts_unused, sysmon_sdats_unused, sysmon_smbts_unused;

    (* DONT_TOUCH = "TRUE" *) SYSMONE4 #(
        .INIT_41(16'h2000),
        .INIT_42(16'h2000),
        .INIT_46(16'h0003),
        .INIT_48(16'h4701),
        .SYSMON_VUSER0_BANK(86), .SYSMON_VUSER0_MONITOR("VCCO"),
        .SYSMON_VUSER1_BANK(87), .SYSMON_VUSER1_MONITOR("VCCO"),
        .SYSMON_VUSER2_BANK(0),  .SYSMON_VUSER2_MONITOR("NONE"),
        .SYSMON_VUSER3_BANK(0),  .SYSMON_VUSER3_MONITOR("NONE")
    ) sysmon_i (
        .DCLK(clk), .DEN(1'b0), .DWE(1'b0), .DADDR(8'h00), .DI(16'h0000), .DO(sysmon_do_unused),
        .DRDY(sysmon_drdy_unused), .RESET(1'b0), .CONVST(1'b0), .CONVSTCLK(1'b0),
        .VP(1'b0), .VN(1'b0), .VAUXP(16'h0000), .VAUXN(16'h0000),
        .I2C_SCLK(1'b0), .I2C_SDA(1'b0), .I2C_SCLK_TS(sysmon_sclts_unused), .I2C_SDA_TS(sysmon_sdats_unused),
        .SMBALERT_TS(sysmon_smbts_unused), .ALM(sysmon_alm_unused), .OT(sysmon_ot_unused),
        .ADC_DATA(sysmon_adc_unused), .CHANNEL(sysmon_ch_unused), .MUXADDR(sysmon_mux_unused),
        .EOC(sysmon_eoc_unused), .EOS(sysmon_eos_unused), .BUSY(sysmon_busy_unused),
        .JTAGBUSY(sysmon_jb_unused), .JTAGLOCKED(sysmon_jl_unused), .JTAGMODIFIED(sysmon_jm_unused)
    );

    // ------------------------------------------------------------------ JTAG-to-AXI4-Lite + registers
    wire [31:0] axil_awaddr, axil_wdata, axil_araddr, axil_rdata;
    wire [2:0]  axil_awprot_unused, axil_arprot_unused;
    wire [3:0]  axil_wstrb;
    wire [1:0]  axil_bresp, axil_rresp;
    wire        axil_awvalid, axil_awready, axil_wvalid, axil_wready, axil_bvalid, axil_bready;
    wire        axil_arvalid, axil_arready, axil_rvalid, axil_rready;

    jtag_axi_0 jtag_axi_i (
        .aclk(clk), .aresetn(!rst),
        .m_axi_awaddr(axil_awaddr), .m_axi_awprot(axil_awprot_unused), .m_axi_awvalid(axil_awvalid),
        .m_axi_awready(axil_awready), .m_axi_wdata(axil_wdata), .m_axi_wstrb(axil_wstrb),
        .m_axi_wvalid(axil_wvalid), .m_axi_wready(axil_wready), .m_axi_bresp(axil_bresp),
        .m_axi_bvalid(axil_bvalid), .m_axi_bready(axil_bready), .m_axi_araddr(axil_araddr),
        .m_axi_arprot(axil_arprot_unused), .m_axi_arvalid(axil_arvalid), .m_axi_arready(axil_arready),
        .m_axi_rdata(axil_rdata), .m_axi_rresp(axil_rresp), .m_axi_rvalid(axil_rvalid), .m_axi_rready(axil_rready)
    );

    logic [8:0] led_sw;
    logic       led_override;

    blinky_regs regs_i (
        .clk(clk), .rst(rst),
        .s_axil_awaddr(axil_awaddr), .s_axil_awvalid(axil_awvalid), .s_axil_awready(axil_awready),
        .s_axil_wdata(axil_wdata), .s_axil_wstrb(axil_wstrb), .s_axil_wvalid(axil_wvalid),
        .s_axil_wready(axil_wready), .s_axil_bresp(axil_bresp), .s_axil_bvalid(axil_bvalid),
        .s_axil_bready(axil_bready), .s_axil_araddr(axil_araddr), .s_axil_arvalid(axil_arvalid),
        .s_axil_arready(axil_arready), .s_axil_rdata(axil_rdata), .s_axil_rresp(axil_rresp),
        .s_axil_rvalid(axil_rvalid), .s_axil_rready(axil_rready),
        .build_id(build_id), .freq_sfp(freq_sfp), .freq_pcie(freq_pcie), .freq_updates(upd_sfp),
        .gpio_in({24'h0, gpio_sync}), .led_value(led_sw), .led_override(led_override)
    );

    // ------------------------------------------------------------------ LEDs
    logic [27:0] div;
    logic [3:0]  scan;
    logic        scan_dir;
    always_ff @(posedge clk) begin
        div <= div + 1'b1;
        if (div[22:0] == '0) begin  // ~12 Hz step
            if (scan == 4'b1000) scan_dir <= 1'b1;
            if (scan == 4'b0001) scan_dir <= 1'b0;
            scan <= scan_dir ? (scan >> 1) : (scan << 1);
        end
        if (rst) begin
            div      <= '0;
            scan     <= 4'b0001;
            scan_dir <= 1'b0;
        end
    end

    // led_sw bit map: [3:0] led, [4] led_r, [5] led_g, [6] led_hb, [8:7] sfp_led
    always_comb begin
        if (led_override) begin
            {sfp_led, led_hb, led_g, led_r, led} = led_sw;
        end else begin
            led     = scan;
            led_r   = 1'b0;
            led_g   = 1'b1;
            led_hb  = div[26];
            sfp_led = ~gpio_sync[3:2];
        end
    end

    wire unused_ok = &{1'b0, upd_pcie, sfp_ref_o_unused, pcie_ref_o_unused};

endmodule

`default_nettype wire
