# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# The LEDs this design drives (board/xdc/led.xdc lists them all).
set_property -dict {PACKAGE_PIN B11 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN B10 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {led[3]}]
set_property -dict {PACKAGE_PIN B9  IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports led_hb]
set_property -dict {PACKAGE_PIN B12 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {sfp_led[0]}]
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports {sfp_led[1]}]
set_false_path -to [get_ports {led[*] led_hb sfp_led[*]}]

# The system clock, the PCIe clocks, the Ethernet transceiver TX clock and the two recovered RX
# clocks are unrelated to each other.
set gt_tx_clk  [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ eth_i/gt_i/* && REF_PIN_NAME == TXOUTCLK}]]
set gt_rx_clk0 [get_clocks -of_objects [get_pins -filter {REF_PIN_NAME == O} -of_objects [get_cells {eth_i/g_rx_userclk[0].*}]]]
set gt_rx_clk1 [get_clocks -of_objects [get_pins -filter {REF_PIN_NAME == O} -of_objects [get_cells {eth_i/g_rx_userclk[1].*}]]]
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_100m] \
    -group [get_clocks -include_generated_clocks pcie_refclk] \
    -group [get_clocks -include_generated_clocks $gt_tx_clk] \
    -group [get_clocks -include_generated_clocks $gt_rx_clk0] \
    -group [get_clocks -include_generated_clocks $gt_rx_clk1]

# The Ethernet frame counters cross into the PCIe user clock in Gray code: their bus skew must stay
# below one destination clock period (4 ns). XDC has no loops, so each counter is listed.
set_bus_skew -from [get_cells {eth_i/g_port[0].cdc_tx/src_gray_reg[*]}]  -to [get_cells {eth_i/g_port[0].cdc_tx/dst_gray_meta_reg[*]}]  3.0
set_bus_skew -from [get_cells {eth_i/g_port[0].cdc_ok/src_gray_reg[*]}]  -to [get_cells {eth_i/g_port[0].cdc_ok/dst_gray_meta_reg[*]}]  3.0
set_bus_skew -from [get_cells {eth_i/g_port[0].cdc_bad/src_gray_reg[*]}] -to [get_cells {eth_i/g_port[0].cdc_bad/dst_gray_meta_reg[*]}] 3.0
set_bus_skew -from [get_cells {eth_i/g_port[0].cdc_seq/src_gray_reg[*]}] -to [get_cells {eth_i/g_port[0].cdc_seq/dst_gray_meta_reg[*]}] 3.0
set_bus_skew -from [get_cells {eth_i/g_port[1].cdc_tx/src_gray_reg[*]}]  -to [get_cells {eth_i/g_port[1].cdc_tx/dst_gray_meta_reg[*]}]  3.0
set_bus_skew -from [get_cells {eth_i/g_port[1].cdc_ok/src_gray_reg[*]}]  -to [get_cells {eth_i/g_port[1].cdc_ok/dst_gray_meta_reg[*]}]  3.0
set_bus_skew -from [get_cells {eth_i/g_port[1].cdc_bad/src_gray_reg[*]}] -to [get_cells {eth_i/g_port[1].cdc_bad/dst_gray_meta_reg[*]}] 3.0
set_bus_skew -from [get_cells {eth_i/g_port[1].cdc_seq/src_gray_reg[*]}] -to [get_cells {eth_i/g_port[1].cdc_seq/dst_gray_meta_reg[*]}] 3.0
