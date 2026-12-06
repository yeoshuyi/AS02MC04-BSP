# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# AMD IBERT for UltraScale+ GTY (no licence needed) on quad 227 at $::ibert_line_rate Gb/s.
# The IP's quad index starts at quad 224, so quad 227 is QUAD3. The line rate must be set before the
# reference clock: the list of legal reference clocks depends on it. With integer-N QPLL0 and a
# 156.25 MHz reference, 10.3125 Gb/s (x66) and 25.0 Gb/s (x80) are legal; 25.78125 Gb/s needs x82.5
# (fractional-N), which the IBERT wizard does not offer.
create_ip -name ibert_ultrascale_gty -vendor xilinx.com -library ip -module_name ibert_0 -dir $::bsp_ip_dir -force
set ip [get_ips ibert_0]
set_property CONFIG.C_PROTOCOL_MAXLINERATE_1 $::ibert_line_rate $ip
set_property CONFIG.C_PROTOCOL_REFCLK_FREQUENCY_1 {156.25} $ip
set_property -dict [list \
    CONFIG.C_SYSCLK_FREQUENCY {100} CONFIG.C_SYSCLK_IS_DIFF {1} CONFIG.C_SYSCLK_MODE_EXTERNAL {1} \
    CONFIG.C_SYSCLK_IO_PIN_LOC_P {E18} CONFIG.C_SYSCLK_IO_PIN_LOC_N {D18} CONFIG.C_SYSCLK_IO_PIN_STD {LVDS} \
    CONFIG.C_PROTOCOL_DATAWIDTH_1 {80} CONFIG.C_PROTOCOL_PLL_1 {QPLL0} \
    CONFIG.C_PROTOCOL_QUAD0 {None} CONFIG.C_REFCLK_SOURCE_QUAD_0 {None} \
    CONFIG.C_PROTOCOL_QUAD3 "Custom_1_/_${::ibert_line_rate}_Gbps" CONFIG.C_REFCLK_SOURCE_QUAD_3 {MGTREFCLK0_227} \
] $ip
