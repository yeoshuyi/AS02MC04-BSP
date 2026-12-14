<!-- SPDX-License-Identifier: MIT -->
<div align="center">

# AS02MC04 BSP

**An open-source Board Support Package for the Alibaba Cloud AS02MC04 FPGA NIC**

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)
[![Vivado 2025.1](https://img.shields.io/badge/Vivado-2025.1-ED1C24.svg?style=flat-square)](docs/dependencies.md)
[![Part XCKU3P](https://img.shields.io/badge/part-XCKU3P--FFVB676-blue.svg?style=flat-square)](docs/pinout.md)
[![SystemVerilog](https://img.shields.io/badge/language-SystemVerilog-8A2BE2.svg?style=flat-square)](lib/rtl)
[![ci](https://img.shields.io/github/actions/workflow/status/yeoshuyi/AS02MC04-BSP/ci.yml?branch=main&label=ci&style=flat-square)](https://github.com/yeoshuyi/AS02MC04-BSP/actions/workflows/ci.yml)
[![commitlint](https://img.shields.io/github/actions/workflow/status/yeoshuyi/AS02MC04-BSP/commitlint.yml?branch=main&label=commitlint&style=flat-square)](https://github.com/yeoshuyi/AS02MC04-BSP/actions/workflows/commitlint.yml)

[Usage](#usage) · [Features](#features) · [Hardware](#hardware) · [Examples](#examples) · [Docs](#docs) · [Attribution](ATTRIBUTION.md) · [Contributing](#contributing)

</div>

---

## About

The AS02MC04 is a retired Alibaba Cloud SmartNIC: an AMD Kintex UltraScale+ XCKU3P with two SFP28 cages
and a PCIe Gen3 x8 edge. There is no public schematic or manual, so this repository collects what is
known about the board (a cross-checked pinout, constraints, quirks) together with build and flash
scripts and example designs. Everything targets AMD Vivado 2025.1, whose free edition covers the XCKU3P.

The examples are written from scratch in SystemVerilog with AXI interfaces. They are linted and
simulated in CI, and the logs of every hardware run are kept in [`docs/evidence/`](docs/evidence).

## Usage

You need Vivado 2025.1, GNU Make, Python 3 and a JTAG cable on the board's JTAG header. The full list is
in [docs/dependencies.md](docs/dependencies.md).

**1. Find the board.** Both commands only read from the card.

```bash
make hw-scan                 # list JTAG cables and find the AS02MC04
make device-info             # IDCODE, DNA, config status, temperature and supply rails
```

**2. Build and load an example.** Loading over JTAG is temporary; a power cycle brings back whatever is in
flash. Each example's README covers its build, tests and register map ([list below](#examples)).

```bash
make -C examples/blinky              # build (a few minutes)
make -C examples/blinky program      # load over JTAG
make -C tests clocks                 # check clocks, bank voltages and register access
```

**3. Make it boot from flash.** Back up the factory image first; it can't be downloaded anywhere. If your
PC fails POST with the card fitted, writing the blinky image fixes it. [docs/flashing.md](docs/flashing.md)
has the details, including how to restore the backup.

```bash
make flash-backup FLASH_BACKUP=~/as02mc04_flash_1.bin                # repeat 3x and vote, see flashing.md
make -C examples/blinky flash FLASH_BACKUP=~/as02mc04_factory.bin    # erase, program, verify
make flash-boot                                                      # reboot the FPGA from flash
```

**4. Start your own design.** This creates a Vivado GUI project with the part, the board files and the
boot settings already set up ([docs/vivado_project.md](docs/vivado_project.md)). Before you write much RTL,
skim [docs/design_guide.md](docs/design_guide.md) for what works well on this chip.

```bash
make new-project NAME=my_design DIR=~/work FLOW=bd    # or FLOW=rtl for a SystemVerilog top level
```

**5. Use it over PCIe.** With [`examples/pcie_dma`](examples/pcie_dma) loaded and the card in a slot,
[`sw/as02dma`](sw/as02dma) drives it from userspace through VFIO (no kernel module), and
[`sw/as02gui`](sw/as02gui) is a small desktop GUI on top of it; [`sw/as02web`](sw/as02web) serves the
same controls to a browser for machines without a display, plus telemetry and Ethernet port tests.

```bash
make -C sw/as02dma && sw/as02dma/build/as02dma test    # after binding the card to vfio-pci
```

**No hardware?** The checks still run:

```bash
make lint                    # Tcl syntax, generated files, links, SPDX headers, Verilator lint
make sim                     # cocotb testbenches (needs the venv from docs/dependencies.md)
make test-sw                 # host driver, GUI and web interface against a mock card
```

## Features

Hardware results are in [`docs/evidence/`](docs/evidence/). Each item says how it was checked.

**Board bring-up**
- JTAG tooling: `make hw-scan` and `make device-info` (DNA, configuration status, SYSMON). Refuses to touch
  any device other than the XCKU3P. Run on the card.
- Pinout and XDC for 78 signals, cross-checked against six community sources and used by every example
  below.
- QSPI flash backup, programming and boot, with a POST-safe flash image. Run on the card.
- Vivado board files and a new-project script for the Vivado GUI (RTL or block design). Checked in Vivado
  2025.1.

**Examples**, all run on the card (own SystemVerilog with AXI interfaces; the IBERT example uses AMD's core)
- Blinky with a clock frequency check.
- GTY IBERT on both SFP lanes: 10.3125 and 25.0 Gb/s, BER below 1e-12.
- JTAG-to-AXI4 memory-mapped bridge.
- 10G and 25G Ethernet with our own MAC and PCS on both cages: near-end loopback, zero frame loss.
- Board management: I2C EEPROMs, SYSMON and 512 KiB UltraRAM over AXI.
- PCIe DMA with XDMA: 2.6 GB/s to the card and 2.3 GB/s from it, at 8 GT/s x4 in a host
  ([bring-up notes](docs/pcie_bringup.md)). It also carries 10G Ethernet test ports on both SFP cages:
  loopback on both cages and an Intel X520 on SFP0 received every frame
  ([log](docs/evidence/pcie_eth_x520.log)).

**Host software for the PCIe example**
- `sw/as02dma`: kernel-bypass VFIO driver, C library, Python binding and command-line tool. Self-test
  passes on the card.
- `sw/as02web`: browser interface with identity, SYSMON, LEDs, a DMA test, telemetry (PCI details, BAR
  addresses, memory map, design and DMA engine registers) and Ethernet port tests (loopback, and a NIC in
  the host in both directions). Run against the card.
- `sw/as02gui`: desktop GUI with the identity, SYSMON, LED and DMA controls, tested against the driver's
  model of the card only.

Known limits: the PCIe link has trained at x4 rather than x8 in the host tried so far, and the PCIe image
loads from flash in about 180 ms, beyond the 100 ms PCIe budget (see
[examples/pcie_dma](examples/pcie_dma/README.md#running-it-in-a-host)). A NIC in a virtual machine cannot
count minimum-size frames at 10G line rate, so the host NIC test checks the card-to-NIC direction at
larger frames.

## Hardware

| | |
|---|---|
| **FPGA** | XCKU3P-FFVB676, standard-voltage part (build target `-1-e`) |
| **Host** | PCIe Gen3 x8 edge (lane 0 on GTY X0Y7, quad 225) |
| **Network** | 2x SFP28 on GTY quad 227 (X0Y15, X0Y14), 156.25 MHz refclk |
| **Clocks** | 100 MHz LVDS system clock (E18/D18), 156.25 MHz SFP refclk, PCIe REFCLK from the slot |
| **Config** | 32 MiB MT25QU256 QSPI flash (1.8 V), JTAG header |
| **I/O** | 9 LEDs, reset button, I2C EEPROMs, SMBus |
| **I/O voltage** | All user I/O is 3.3 V (measured, banks 86/87) |
| **Memory** | No external DRAM |

The full pin list, with sources and conflicts, is in [docs/pinout.md](docs/pinout.md) and
[`board/pinout.csv`](board/pinout.csv).

## Examples

The examples use our own SystemVerilog with AXI4, AXI4-Lite and AXI4-Stream interfaces. Community
projects (Taxi, the Corundum ports) were used as references for board facts only; no code was copied.

| Example | What it shows |
|---------|---------------|
| [`examples/blinky`](examples/blinky) | Bring-up design: LEDs, clock frequency check, flash image |
| [`examples/ibert_sfp`](examples/ibert_sfp) | GTY bit-error-ratio test of both SFP lanes at 10.3125 and 25.0 Gb/s |
| [`examples/jtag_axi_bridge`](examples/jtag_axi_bridge) | JTAG-to-AXI4 master and an AXI4 RAM, scripted from Vivado Tcl |
| [`examples/eth_sfp`](examples/eth_sfp) | 10GBASE-R / 25GBASE-R Ethernet: own MAC + PCS, frame generator and checker, both cages |
| [`examples/board_mgmt`](examples/board_mgmt) | 512 KiB UltraRAM over AXI4, read-only I2C (FRU EEPROMs, SMBus, SFP modules), SYSMON over AXI4-Lite |
| [`examples/pcie_dma`](examples/pcie_dma) | PCIe Gen3 XDMA endpoint (x8, trains x4 in the host tried): host DMA to 512 KiB UltraRAM over AXI4, registers, SYSMON and 10G Ethernet test ports on both SFP cages over AXI4-Lite |

## Repository layout

```text
board/
  pinout.csv              every known pin, with sources
  xdc/                    per-interface constraint fragments
  as02mc04_master.xdc     all constraints in one file
  board_files/            Vivado board files (set_param board.repoPaths)
examples/                 example designs (one directory each)
lib/rtl/                  reusable SystemVerilog modules
lib/tb/                   cocotb testbenches for lib/rtl
sw/as02dma/               kernel-bypass (VFIO) driver and tool for the PCIe example
sw/as02gui/               desktop GUI for the PCIe example
sw/as02web/               browser interface for the PCIe example
sw/tests/                 tests of the Python binding, tool, GUI and web interface (mock card)
scripts/                  Vivado Tcl build, program and flash flows, helpers
tests/                    non-destructive hardware tests and Python tests
docs/                     guides, sources and hardware evidence
```

## Docs

| Document | Contents |
|----------|----------|
| [dependencies.md](docs/dependencies.md) | Tools, versions and hardware you need |
| [hardware.md](docs/hardware.md) | Block diagram, clocks, transceivers, banks, configuration, power |
| [vivado_project.md](docs/vivado_project.md) | Start your own design in the Vivado GUI with the board preset |
| [design_guide.md](docs/design_guide.md) | Good design practice for the KU3P on this board, with measured experiments |
| [pinout.md](docs/pinout.md) | Pin-by-pin cross-check and resolved conflicts |
| [flashing.md](docs/flashing.md) | Backup, program, boot and restore the QSPI flash |
| [pcie_bringup.md](docs/pcie_bringup.md) | Bringing up the PCIe example in a host: diagnosis, root cause, link width |
| [troubleshooting.md](docs/troubleshooting.md) | Known problems and fixes |
| [sources.md](docs/sources.md) | Community sources, licences and how each is used |
| [ATTRIBUTION.md](ATTRIBUTION.md) | Credits for every project and article this BSP draws on |
| [evidence/](docs/evidence) | Logs from runs on real hardware |

## Safety

Always back up the flash before writing to it, and keep the backup somewhere safe. You can't brick the
board with a bad flash image: JTAG works whatever is in flash, so you can always load a bitstream and
write the flash again.

## Contributing

Issues and pull requests are welcome, especially findings from other boards. See
[CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md); changes are listed in
[CHANGELOG.md](CHANGELOG.md).

## Acknowledgements

This BSP builds on community reverse-engineering of the AS02MC04. Every project and article it
draws on is credited on the [Attribution](ATTRIBUTION.md) page, with its licence and what we used.
The main ones:

- **Alex Forencich**, [Taxi](https://github.com/fpganinja/taxi) (AS02MC04 board constraints and device map)
- **TiferKing**, [as02mc04_hack](https://github.com/TiferKing/as02mc04_hack) (Vivado board files and signal names)
- **Chester Gillon**, [Notes about Alibaba Cloud AS02MC04 NIC Card](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c)
- **quake0day**, [alibaba-as02mc04-corundum](https://github.com/quake0day/alibaba-as02mc04-corundum), and
  **jyohukuchan**, [Alibaba-XCKU3P-FPGA-25G-and-RDMA](https://github.com/jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA) (Corundum ports)
- **dkozel**, [Alibaba-Cloud-FPGA](https://github.com/dkozel/Alibaba-Cloud-FPGA) (collection of notes)
- **controlpaths.com**, [AS02MC04 Kintex UltraScale+ NIC](https://www.controlpaths.com/2026/01/18/as02mc04-kintex-ultrascale-plus/) (SFP GT placement)
- **fox_charon**, [cnblogs write-up](https://www.cnblogs.com/foxcharon/p/23519658) (factory flash layout)

The pinout source keys are defined in [docs/sources.md](docs/sources.md).

## License

MIT, see [LICENSE](LICENSE).
