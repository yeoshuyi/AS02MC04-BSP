# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# GTY quad 227. Channels 3/2 are the SFP cages (same pins as board/xdc/sfp_gt.xdc).
# Channels 0/1 are not wired to a cage; they are constrained only so all four core ports are placed.
set_property PACKAGE_PIN A4 [get_ports {gt_rx_p[3]}]
set_property PACKAGE_PIN B7 [get_ports {gt_tx_p[3]}]
set_property PACKAGE_PIN B2 [get_ports {gt_rx_p[2]}]
set_property PACKAGE_PIN D7 [get_ports {gt_tx_p[2]}]
set_property PACKAGE_PIN C4 [get_ports {gt_rx_p[1]}]
set_property PACKAGE_PIN E5 [get_ports {gt_tx_p[1]}]
set_property PACKAGE_PIN D2 [get_ports {gt_rx_p[0]}]
set_property PACKAGE_PIN F7 [get_ports {gt_tx_p[0]}]
set_property -dict {PACKAGE_PIN B9 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports led_hb]
set_false_path -to [get_ports led_hb]
# The GT clocks (from the 156.25 MHz SFP oscillator) and clk_100m come from independent oscillators;
# the IBERT core synchronises every crossing internally, as in AMD's IBERT example design.
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks clk_100m] \
    -group [get_clocks -include_generated_clocks sfp_refclk]
