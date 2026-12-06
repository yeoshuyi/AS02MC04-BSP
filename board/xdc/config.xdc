# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
# Configuration and bitstream settings for the AS02MC04.
# Bank 0 runs at 1.8 V: the configuration flash is a Micron MT25QU256 (1.8 V, 256 Mbit, QSPI).
# Settings follow fpganinja/taxi (AS02MC04 board support) and Chester Gillon's notes; see docs/sources.md.
set_property CFGBVS GND                                [current_design]
set_property CONFIG_VOLTAGE 1.8                        [current_design]
set_property CONFIG_MODE SPIx4                         [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4           [current_design]
# 32 MiB flash: addresses above 16 MiB need 4-byte addressing.
set_property BITSTREAM.CONFIG.SPI_32BIT_ADDR YES       [current_design]
# Fast configuration clock + compression keep load time short (PCIe expects the endpoint within ~100 ms).
set_property BITSTREAM.CONFIG.CONFIGRATE 72.9          [current_design]
set_property BITSTREAM.CONFIG.SPI_FALL_EDGE YES        [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE           [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLUP         [current_design]
set_property BITSTREAM.CONFIG.OVERTEMPSHUTDOWN ENABLE  [current_design]
# USR_ACCESS carries the build timestamp so a running image can be identified over JTAG.
set_property BITSTREAM.CONFIG.USR_ACCESS TIMESTAMP     [current_design]
