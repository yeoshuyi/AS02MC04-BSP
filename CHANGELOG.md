<!-- SPDX-License-Identifier: MIT -->
# Changelog

All notable changes to this project are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-12-14

First public version. Hardware results are in [`docs/evidence/`](docs/evidence/).

### Added
- `pcie_dma` 1.1: 10G Ethernet test ports on both SFP cages, with the eth_sfp register map at BAR 0
  offset 0x2000. The eth_sfp ports are now a module (`eth_sfp_ports`) shared by both examples.
- Ethernet port tests in the browser interface: port status and counters, loopback and polarity settings,
  a loopback self-test, and a test of a port against a host NIC. The mock card models the two ports.
- `docs/pcie_bringup.md`: the PCIe example in a host slot, the diagnosis of a closed root port memory
  window, link width observations and measured DMA throughput. Hardware test logs from 2026-12-14.
- Pinout (`board/pinout.csv`, 78 signals, cross-checked against six community sources) with a generator for
  per-interface XDC fragments, a master XDC, Vivado board files and `docs/pinout.md`.
- Guarded JTAG tooling: `make hw-scan`, `make device-info`. Refuses to touch any device other than the
  XCKU3P.
- QSPI flash backup with majority vote, POST-safe flash image and flashing guide.
- Examples, all with AXI interfaces and Tcl batch builds:
  - `blinky`: clocks and LEDs bring-up
  - `ibert_sfp`: GTY bit-error-ratio test on both SFP lanes
  - `jtag_axi_bridge`: JTAG-to-AXI4 memory-mapped access
  - `eth_sfp`: own 10GBASE-R / 25GBASE-R MAC and PCS on both cages
  - `board_mgmt`: 512 KiB UltraRAM, read-only I2C (FRU EEPROMs, SFP presence) and SYSMON over AXI4-Lite
  - `pcie_dma`: XDMA Gen3 x8 endpoint with AXI4 DMA to UltraRAM and AXI4-Lite registers
- `make new-project`: Vivado GUI project with the board part, as RTL or block design.
- `sw/as02dma`: kernel-bypass (VFIO) driver, C library, Python binding and `as02dma` tool for the PCIe example;
  `sw/as02gui`: desktop GUI on top of it.
- `sw/as02web`: browser interface with the same controls as the GUI, for machines without a display.
- `as02web` telemetry view: PCI details, BAR addresses, a memory map, decoded design registers, the user
  clock frequency, SYSMON minimum and maximum, and the DMA engine's registers (`as02_read_engine32`).
- Reusable SystemVerilog library (`lib/rtl`) with cocotb testbenches (`lib/tb`).
- Non-destructive hardware tests (`make -C tests ...`) and host scripts for Ethernet and PCIe DMA.
- Documentation: hardware reference, pinout, flashing, troubleshooting, dependencies, sources and
  attribution.

### Fixed
- `pcie_dma` enumerates as class 05/80/00 (other memory controller) instead of the XDMA default 07/00/01,
  a 16450 serial port that the host's `8250_pci` driver would try to claim.
- `bsp_axil_drp`: after a timeout, new accesses wait for the late DRDY (or a second timeout), so it can no
  longer complete the next access with stale data.
- I2C reader: a device holding SCL low no longer hangs it. After 25 ms (`STRETCH_US`) it releases the bus,
  sets STATUS bit 3 and sends a STOP before the next transaction on that bus.
- `tests/clocks` accepts a spread-spectrum PCIe reference clock (PCIe CEM: 100 MHz ±300 ppm, down-spread up
  to 0.5 %); a host slot reading 99.769 MHz used to fail.
- `sw/as02dma`: a DMA timeout now waits for the engine to stop before returning, and refuses further DMA
  if it will not; the BAR bounds check no longer wraps for addresses near 4 GiB.
- Vivado scratch and router debug files stay in each example's `build/` directory instead of the source tree.
- `bsp_axil_i2c_reader`: a bus number the instance does not have ends with no-acknowledge instead of
  reading another bus.
- `pcie_dma`: the SYSMON ADC clock is divided down to 5 MHz from the 250 MHz XDMA clock (it ran at 7.8 MHz,
  above the 5.2 MHz limit). The AXI4-Lite registers are documented on BAR 0, where the XDMA core puts them.
- `sw/as02dma`: a transfer is complete only once the engine reports descriptor-stopped, not when it first
  reads idle; a VFIO permission error is reported as such. The tool refuses register arguments wider than
  32 bits and files larger than card memory instead of truncating them.
- Python binding: raises on use after `close()` and on register addresses outside 32 bits, and imports on
  Python 3.10. The GUI opens even if a register read fails and keeps each error visible.
- Builds: a bitstream that failed timing is deleted, and `make flash-image` fails when Vivado does.
- `flash.tcl` checks its arguments before opening the board; failed JTAG-to-AXI transactions are no
  longer hidden by `-quiet`.
- `analyze_flash.py` handles empty and truncated dumps.
- `bsp_eth_mac_rx`: a frame broken by an error character in its first data word is delivered as a bad
  frame (tuser set) instead of disappearing.
- `bsp_axil_i2c_reader`: writes to DEVICE, ADDRESS and LENGTH are ignored while a transaction runs, as
  writes to CONTROL already were.
- Builds fail when a `set_bus_skew` constraint is violated; Vivado reports these outside WNS/WHS.

### Changed
- Library modules stop elaboration with a message when a parameter is set to a value they do not support.
- `make test-sw` also runs the driver tests under AddressSanitizer and UBSan.
- `sw/as02dma` uses a 2 MiB hugepage for its DMA buffer when one is available; `as02dma bench` also reports
  64-byte transfer latency.

[Unreleased]: https://github.com/yeoshuyi/AS02MC04-BSP/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/yeoshuyi/AS02MC04-BSP/releases/tag/v0.1.0
