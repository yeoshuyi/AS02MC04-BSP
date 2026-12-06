# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
set_property -dict {PACKAGE_PIN B9 IOSTANDARD LVCMOS33 SLEW SLOW DRIVE 12} [get_ports led_hb]
set_false_path -to [get_ports led_hb]
