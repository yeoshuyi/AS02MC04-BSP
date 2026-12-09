<!-- SPDX-License-Identifier: MIT -->
# AS02MC04 hardware reference

The Alibaba Cloud AS02MC04 is a half-height PCIe SmartNIC built around an AMD Kintex UltraScale+ XCKU3P.
No vendor schematic or manual is public. Everything here is either measured on our board (linked to
[`docs/evidence/`](evidence/)) or cross-checked across the community sources in [sources.md](sources.md).
The full pin list is in [pinout.md](pinout.md).

## Block diagram

```
                     ┌──────────────────────────── XCKU3P-FFVB676-1-E ────────────────────────────┐
  PCIe Gen3 x8 edge ═╪═ GTY quads 224/225 (lane 0 = X0Y7) ── PCIE40E4_X0Y0                     │
  PCIe REFCLK 100M ──┼─ MGTREFCLK1_225 (T7/T6)                                                  │
  PERST# ────────────┼─ A9 (bank 86)                                                            │
  SMBus ─────────────┼─ G9/G10 ── 24Cxx EEPROM @0x50 ("SYS_FRU")                                │
                     │                                                                          │
  SFP28 cage 0 ══════╪═ GTY X0Y15 ─┐ quad 227, QPLL0 shared                                     │
  SFP28 cage 1 ══════╪═ GTY X0Y14 ─┘ MGTREFCLK0_227 (K7/K6) ◀── 156.25 MHz oscillator (Y1)      │
  SFP sideband ──────┼─ MOD_ABS, LOS, TX_FAULT, I2C per cage (banks 86/87); no TX_DISABLE pin   │
                     │                                                                          │
  100 MHz LVDS (Y2) ─┼─ E18/D18 (HP bank 67, 1.8 V)                                             │
  Local I2C ─────────┼─ J14/J15 ── 24Cxx EEPROM @0x51 ("FPGA_FRU")                              │
  9 LEDs, SW1 ───────┼─ banks 86/87 (HD, 3.3 V)                                                 │
  QSPI flash ────────┼─ MT25QU256, 32 MiB, 1.8 V, Master SPI x4                                 │
  JTAG header ───────┼─ any AMD-supported cable; this BSP uses a Digilent cable              │
                     └──────────────────────────────────────────────────────────────────────────┘
  No external DRAM.
```

## FPGA

| | |
|---|---|
| Device | XCKU3P-FFVB676, IDCODE `0x04A63093` ([m1_hw_scan.log](evidence/m1_hw_scan.log)) |
| Speed grade | Build target `-1-e`. The DNA identifies the actual grade; see [troubleshooting](troubleshooting.md#speed-grade--1-or--2) |
| Core voltage | VCCINT 0.850 V, so it is a standard part, not low-voltage `-1L/-2L` ([m8_sysmon.log](evidence/m8_sysmon.log)) |
| Resources | 162 k LUTs, 360 BRAM36 (1.6 MiB), 48 URAM (1.7 MiB), 1368 DSPs, 16 GTY |

## Clocks

| Clock | Pins | Frequency (measured) | Use |
|---|---|---|---|
| System, LVDS oscillator Y2 | E18/D18, HP bank 67 | 99.986 MHz, timed against the host over JTAG ([m2_clocks.log](evidence/m2_clocks.log)) | General logic |
| SFP reference, oscillator Y1 | K7/K6, MGTREFCLK0_227 | 156.249 MHz | SFP transceivers: 10.3125 Gb/s integer, 25.78125 Gb/s fractional-N |
| PCIe reference | T7/T6, MGTREFCLK1_225 | 100 MHz from the slot | PCIe only. Absent when the card is not in a PCIe slot (e.g. on a powered riser) |

## Transceivers

| Function | GTY channels | Notes |
|---|---|---|
| PCIe x8 | X0Y7..X0Y0 = lanes 0..7 (quads 225, 224) | Lane order is reversed with respect to the XDMA default; see [`examples/pcie_dma`](../examples/pcie_dma) |
| SFP0 | X0Y15 (A4/A3 RX, B7/B6 TX) | Quad 227 |
| SFP1 | X0Y14 (B2/B1 RX, D7/D6 TX) | Quad 227 |

Both SFP lanes run error-free at 10.3125 and 25.0 Gb/s in internal loopback (BER < 1e-12,
[m4_ibert.log](evidence/m4_ibert.log)). Our own Ethernet MAC/PCS runs at 10.3125 and 25.78125 Gb/s with
zero frame loss ([m5m6_eth10g.log](evidence/m5m6_eth10g.log), [m5m6_eth25g.log](evidence/m5m6_eth25g.log)).

## I/O banks and voltages

| Bank | Type | VCCO | Signals |
|---|---|---|---|
| 67 | HP | 1.8 V (required by the LVDS clock) | 100 MHz clock; `onewire` (A15) |
| 86 | HD | 3.28 V measured | LEDs, PERST#, SFP1 sideband, SMBus, GPIO |
| 87 | HD | 3.28 V measured | SW1, SFP0 sideband, local I2C |

The 3.3 V VCCO was measured with SYSMON ([m2_clocks.log](evidence/m2_clocks.log),
[m8_sysmon.log](evidence/m8_sysmon.log)). One community board file uses LVCMOS18 for these banks, which
is wrong; see [pinout.md](pinout.md).

## Configuration

| | |
|---|---|
| Mode | Master SPI (`M[2:0] = 001`), x4, 1.8 V |
| Flash | Micron MT25QU256, 32 MiB, 4-byte addressing |
| Factory image | Two images at 0x50 and 0x1001050, no fallback; it can make some hosts fail POST |
| BSP images | Compressed, 72.9 MHz configuration clock; see [flashing.md](flashing.md) |

JTAG always works, whatever the flash holds. The flash can be backed up, written and verified over JTAG with
`make flash-*` ([m3_flash.log](evidence/m3_flash.log)).

## I2C and management

| Bus | Pins | Devices found on our board ([m8_eeprom.log](evidence/m8_eeprom.log)) |
|---|---|---|
| Local I2C | J14/J15 | 24Cxx EEPROM at 0x51, blank |
| PCIe SMBus | G9/G10 | 24Cxx EEPROM at 0x50, programmed. Other sources list a PCA9535 at 0x20; it did not answer on our board |
| SFP0 / SFP1 | C13/C14, D10/D11 | Module EEPROM (0x50/0x51) when a module is fitted |

There is no TX_DISABLE pin on either cage. A design must keep transmitters quiet itself, for example by
holding the transceiver in reset.

## Memory

There is no external DRAM. The board was designed as a NIC and keeps all state on chip. The largest
single memory is 48 URAM blocks (1.7 MiB). [`examples/board_mgmt`](../examples/board_mgmt) maps 512 KiB of
UltraRAM over AXI4.

## Power and thermal

SYSMON readings at idle, with a design loaded and the card on a powered riser with no airflow
([m8_sysmon.log](evidence/m8_sysmon.log)):

| Rail | Reading | Specification (DS922) |
|---|---|---|
| Die temperature | 27–35 °C | 0–100 °C (commercial) |
| VCCINT | 0.850 V | 0.825–0.876 V |
| VCCAUX | 1.808 V | 1.746–1.854 V |
| VCCBRAM | 0.850 V | 0.825–0.876 V |

The passive heatsink is designed for server airflow, so on an open bench the card needs a fan for
long runs. `make device-info` and `make -C tests sysmon` fail when the die is above 85 °C, and every BSP
bitstream enables the FPGA's over-temperature shutdown (`OVERTEMPSHUTDOWN` in `board/xdc/config.xdc`).

## Vivado board files

`board/board_files/as02mc04/1.0` is generated from `board/pinout.csv` by `scripts/gen_board_files.py`. It
gives the board part `as02mc04-bsp:as02mc04:part0:1.0` with these interfaces for IP integrator: the 100 MHz
clock, the 4 user LEDs, the status LEDs, SFP status inputs, the reset button and the four I2C buses.
Transceiver pins are not included, because the GT IP places them. To use it:

```tcl
set_param board.repoPaths [list /path/to/AS02MC04-BSP/board/board_files]
create_project my_design ./my_design -part xcku3p-ffvb676-1-e
set_property board_part as02mc04-bsp:as02mc04:part0:1.0 [current_project]
```

`make -C tests board_files` checks that Vivado loads them ([m9_board_files.log](evidence/m9_board_files.log)).

