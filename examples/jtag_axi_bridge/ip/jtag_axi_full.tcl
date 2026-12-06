# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# JTAG-to-AXI master (AMD IP, no licence needed): full AXI4 with bursts, 32-bit data, 1-bit ID.
create_ip -name jtag_axi -vendor xilinx.com -library ip -module_name jtag_axi_full -dir $::bsp_ip_dir -force
set_property -dict [list CONFIG.PROTOCOL {0} CONFIG.M_AXI_ADDR_WIDTH {32} CONFIG.M_AXI_DATA_WIDTH {32} \
    CONFIG.M_AXI_ID_WIDTH {1}] [get_ips jtag_axi_full]
