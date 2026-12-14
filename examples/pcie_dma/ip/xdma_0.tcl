# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# AMD DMA/Bridge Subsystem for PCI Express (XDMA), PCIe Gen3 x8 endpoint, AXI4 memory-mapped.
# * The board routes PCIe lane 0 to GTY X0Y7 (quad 225, top channel), lane 7 to X0Y0: select quad
#   225 with lane order "Top". Choosing the quad needs mode_selection Advanced and en_gt_selection.
# * Gen3 x8 gives a 256-bit AXI interface at 250 MHz.
# * One H2C and one C2H DMA channel, plus an AXI4-Lite master on BAR 0 for user registers. With that
#   master enabled the XDMA's own registers move to BAR 1.
# * Vendor/device ID 10EE:9038 is the XDMA default for Gen3 x8, recognised by AMD's dma_ip_drivers.
# * Class code 05/80/00 (other memory controller). The IP's endpoint default is 07/00/01, a 16450
#   serial port, which the host's 8250_pci driver would try to claim. The menus are set to match so
#   the class stays the same if the IP's class code lookup assistant is turned on.
create_ip -name xdma -vendor xilinx.com -library ip -module_name xdma_0 -dir $::bsp_ip_dir -force
set ip [get_ips xdma_0]
set_property -dict {CONFIG.mode_selection Advanced CONFIG.en_gt_selection true} $ip
set_property -dict [list \
    CONFIG.pl_link_cap_max_link_width {X8} \
    CONFIG.pl_link_cap_max_link_speed {8.0_GT/s} \
    CONFIG.ref_clk_freq {100_MHz} \
    CONFIG.select_quad {GTY_Quad_225} \
    CONFIG.lane_order {Top} \
    CONFIG.xdma_rnum_chnl {1} CONFIG.xdma_wnum_chnl {1} \
    CONFIG.axilite_master_en {true} CONFIG.axilite_master_size {64} CONFIG.axilite_master_scale {Kilobytes} \
    CONFIG.pf0_device_id {9038} \
    CONFIG.pf0_base_class_menu {Memory_controller} CONFIG.pf0_sub_class_interface_menu {Other_memory_controller} \
    CONFIG.pf0_class_code_base {05} CONFIG.pf0_class_code_sub {80} CONFIG.pf0_class_code_interface {00} \
    CONFIG.cfg_mgmt_if {false} \
] $ip
