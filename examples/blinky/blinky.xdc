# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Example-specific timing: the Gray-coded counters in bsp_freq_counter cross into clk_100m.
# Bound the bus skew to one period of the fastest measured clock (156.25 MHz).
set_max_delay -datapath_only 6.4 \
    -from [get_cells -hier -filter {NAME =~ *freq_*_i/meas_gray_reg[*]}] \
    -to   [get_cells -hier -filter {NAME =~ *freq_*_i/gray_sync1_reg[*]}]
