<!-- SPDX-License-Identifier: MIT -->
<div align="center">

# AS02MC04 BSP

**An open-source Board Support Package for the Alibaba Cloud AS02MC04 FPGA NIC**

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)
[![Vivado 2025.1](https://img.shields.io/badge/Vivado-2025.1-ED1C24.svg?style=flat-square)](docs/dependencies.md)
[![Part XCKU3P](https://img.shields.io/badge/part-XCKU3P--FFVB676-blue.svg?style=flat-square)](docs/pinout.md)
[![SystemVerilog](https://img.shields.io/badge/language-SystemVerilog-8A2BE2.svg?style=flat-square)](lib/rtl)
[![commitlint](https://img.shields.io/github/actions/workflow/status/yeoshuyi/AS02MC04-BSP/commitlint.yml?branch=main&label=commitlint&style=flat-square)](https://github.com/yeoshuyi/AS02MC04-BSP/actions/workflows/commitlint.yml)

[Quick start](#quick-start) · [Hardware](#hardware) · [Examples](#examples) · [Docs](#docs) · [Attribution](ATTRIBUTION.md) · [Contributing](#contributing)

</div>

---

## What is this

The AS02MC04 is a retired cloud SmartNIC built around an AMD/Xilinx Kintex UltraScale+ **XCKU3P**.
It has two SFP28 cages and a PCIe Gen3 x8 edge. There is no vendor
schematic or manual, so this repository collects verified pinouts, constraints, build and flash
tooling, and example designs. You can go from "card in a slot" to your own bitstream with
**AMD Vivado 2025.1**. The free edition supports the XCKU3P.

- **Verified pinout**: 78 signals cross-checked against six community sources
- **Ready-made constraints**: per-interface XDC fragments plus one master XDC
- **Read-only bring-up tools**: JTAG scan and device info (IDCODE, DNA, config status, SYSMON)
- **Safe flashing**: backup, program, verify and boot from the QSPI flash, with a POST-safe image
- **Clean-room examples**: our own SystemVerilog with AXI4 / AXI4-Lite / AXI4-Stream interfaces
- **Tested**: Verilator lint and cocotb simulation; hardware results kept in [`docs/evidence/`](docs/evidence)

## Quick start

You need Vivado 2025.1, GNU Make, Python 3 and a JTAG cable on the board's JTAG header.
See [docs/dependencies.md](docs/dependencies.md) for the full list.

```bash
make hw-scan                 # find the board on your JTAG cables
make device-info             # IDCODE, DNA, config status, temperature and rails (read-only)
make -C examples/blinky      # build the bring-up design (Vivado 2025.1)
make -C tests clocks         # load it over JTAG and check clocks and bank voltages
```

Without hardware, you can still run the checks:

```bash
make lint                    # Tcl syntax, generated files, links, SPDX headers, Verilator lint
make sim                     # cocotb testbenches (see docs/dependencies.md for the venv)
make test-sw                 # host driver and GUI against a mock card
```

To start your own design in the Vivado GUI, see [docs/vivado_project.md](docs/vivado_project.md):

```bash
make new-project NAME=my_design DIR=~/work FLOW=bd    # or FLOW=rtl for a SystemVerilog top level
```

To write the design to flash so it boots on power-up, follow [docs/flashing.md](docs/flashing.md):

```bash
make flash-backup FLASH_BACKUP=~/as02mc04_flash_1.bin                # back up first, always
make -C examples/blinky flash FLASH_BACKUP=~/as02mc04_factory.bin    # erase, program, verify
make flash-boot                                                      # reconfigure from flash
```

## Status

| Feature | Status |
|---------|:------:|
| JTAG tooling + device-info | ✅ |
| Pinout + XDC (78 signals cross-checked against six sources) | ✅ |
| Blinky bring-up + clock check | ✅ |
| QSPI flash backup / program / boot + POST-safe image | ✅ |
| GTY IBERT on SFP lanes (10.3125 / 25.0 Gb/s, BER < 1e-12) | ✅ |
| JTAG-to-AXI4 memory-mapped bridge example | ✅ |
| 10G / 25G Ethernet example, own MAC + PCS (both cages, near-end loopback, zero frame loss) | ✅ |
| PCIe DMA example (XDMA Gen3 x8; builds and simulates, host test pending) | 🚧 |
| I2C EEPROMs / SYSMON / 512 KiB UltraRAM over AXI (board_mgmt) | ✅ |
| Vivado board files (loaded and checked in Vivado 2025.1) | ✅ |
| New-project script for the Vivado GUI (RTL or block design) | ✅ |
| Kernel-bypass PCIe DMA driver (VFIO, `sw/as02dma`; tested against a mock card) | 🚧 |
| PCIe card GUI (`sw/as02gui`: identity, SYSMON, LEDs, DMA test) | 🚧 |

✅ verified on hardware · 🚧 in progress · 📋 planned.
Track progress in the [milestones](https://github.com/yeoshuyi/AS02MC04-BSP/issues?q=label%3Amilestone).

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

All example code is written from scratch in SystemVerilog with AXI4 / AXI4-Lite / AXI4-Stream
interfaces. Community projects (Taxi, Corundum ports) were used as references for board facts only.
No code was copied from them.

| Example | What it shows |
|---------|---------------|
| [`examples/blinky`](examples/blinky) | Bring-up design: LEDs, clock frequency check, flash image |
| [`examples/ibert_sfp`](examples/ibert_sfp) | GTY bit-error-ratio test of both SFP lanes at 10.3125 and 25.0 Gb/s |
| [`examples/jtag_axi_bridge`](examples/jtag_axi_bridge) | JTAG-to-AXI4 master and an AXI4 RAM, scripted from Vivado Tcl |
| [`examples/eth_sfp`](examples/eth_sfp) | 10GBASE-R / 25GBASE-R Ethernet: own MAC + PCS, frame generator and checker, both cages |
| [`examples/board_mgmt`](examples/board_mgmt) | 512 KiB UltraRAM over AXI4, read-only I2C (FRU EEPROMs, SMBus, SFP modules), SYSMON over AXI4-Lite |
| [`examples/pcie_dma`](examples/pcie_dma) | PCIe Gen3 x8 XDMA endpoint: host DMA to 512 KiB UltraRAM over AXI4, registers and SYSMON over AXI4-Lite |

## Repository layout

```text
board/
  pinout.csv              every known pin, with sources
  xdc/                    per-interface constraint fragments
  as02mc04_master.xdc     all constraints in one file
  board_files/            Vivado board files (set_param board.repoPaths)
examples/                 example designs (one directory each)
lib/rtl/                  reusable SystemVerilog modules
sw/as02dma/               kernel-bypass (VFIO) driver and tool for the PCIe example
sw/as02gui/               desktop GUI for the PCIe example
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
| [troubleshooting.md](docs/troubleshooting.md) | Known problems and fixes |
| [sources.md](docs/sources.md) | Community sources, licences and how each is used |
| [ATTRIBUTION.md](ATTRIBUTION.md) | Credits for every project and article this BSP draws on |
| [evidence/](docs/evidence) | Logs from runs on real hardware |

## Safety

- **Always back up the flash before writing to it.** The factory image cannot be downloaded
  anywhere. Take several readbacks and majority-vote them as described in
  [docs/flashing.md](docs/flashing.md).
- **A bad flash image cannot brick the board.** JTAG always works, whatever is in flash, so you
  can load a bitstream over JTAG and reprogram the flash.

## Contributing

Issues and pull requests are welcome; start with [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Use the [issue templates](.github/ISSUE_TEMPLATE) and the
[pull request template](.github/PULL_REQUEST_TEMPLATE.md). Changes are listed in [CHANGELOG.md](CHANGELOG.md). Commits follow
[Conventional Commits](https://www.conventionalcommits.org/), which CI checks with commitlint.
Run `make lint` and `make sim` before opening a PR. If you change anything that touches hardware,
include the log in `docs/evidence/`.

## Acknowledgements

This BSP builds on community reverse-engineering of the AS02MC04. Every project and article it
draws on is credited, with its licence and what we used, on the **[Attribution](ATTRIBUTION.md)**
page. The main ones:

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
