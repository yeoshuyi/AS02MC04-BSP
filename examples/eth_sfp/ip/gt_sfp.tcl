# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# GTY transceiver wizard for both SFP cages, used as a raw PMA only (the BASE-R PCS is in lib/rtl).
# Channel X0Y15 = SFP0, X0Y14 = SFP1; reference clock 156.25 MHz on MGTREFCLK0_227.
#   $::eth_rate 10g: 10.3125 Gb/s, 64-bit user and internal width, all user clocks 161.13 MHz
#   $::eth_rate 25g: 25.78125 Gb/s, 128-bit user / 64-bit internal width, USRCLK 402.83 MHz and
#                    USRCLK2 201.42 MHz. 25.78125 Gb/s is 156.25 MHz x 165, which needs the QPLL
#                    fractional-N mode (feedback divider 82.5, numerator 2^23 of 2^24).
# RX user clocks are built per channel in the example (each cage may face a different partner).
create_ip -name gtwizard_ultrascale -vendor xilinx.com -library ip -module_name gt_sfp -dir $::bsp_ip_dir -force
set ip [get_ips gt_sfp]
set_property CONFIG.preset {GTY-10GBASE-R} $ip
if {$::eth_rate eq "25g"} {
    # Order matters: line rate, then the fractional numerator, then the reference clock.
    set_property -dict {CONFIG.TX_LINE_RATE 25.78125 CONFIG.RX_LINE_RATE 25.78125} $ip
    set_property -dict {CONFIG.TX_QPLL_FRACN_NUMERATOR 8388608 CONFIG.RX_QPLL_FRACN_NUMERATOR 8388608} $ip
    set_property -dict {CONFIG.TX_REFCLK_FREQUENCY 156.25 CONFIG.RX_REFCLK_FREQUENCY 156.25} $ip
    set user_w 128
} else {
    set user_w 64
}
set_property -dict [list \
    CONFIG.CHANNEL_ENABLE {X0Y15 X0Y14} \
    CONFIG.TX_MASTER_CHANNEL {X0Y15} CONFIG.RX_MASTER_CHANNEL {X0Y15} \
    CONFIG.TX_DATA_ENCODING {RAW} CONFIG.RX_DATA_DECODING {RAW} \
    CONFIG.TX_USER_DATA_WIDTH $user_w CONFIG.TX_INT_DATA_WIDTH {64} \
    CONFIG.RX_USER_DATA_WIDTH $user_w CONFIG.RX_INT_DATA_WIDTH {64} \
    CONFIG.TX_REFCLK_SOURCE {X0Y15 clk0 X0Y14 clk0} CONFIG.RX_REFCLK_SOURCE {X0Y15 clk0 X0Y14 clk0} \
    CONFIG.FREERUN_FREQUENCY {100} \
    CONFIG.LOCATE_TX_USER_CLOCKING {CORE} CONFIG.LOCATE_RX_USER_CLOCKING {EXAMPLE_DESIGN} \
    CONFIG.ENABLE_OPTIONAL_PORTS {loopback_in rxpolarity_in txpolarity_in qpll0lock_out} \
] $ip
