<!-- SPDX-License-Identifier: MIT -->
# Project report

This report checks the BSP against the original assignment: each requirement (R) and quality criterion (C),
how it is met, and the evidence. Hardware logs are in [`docs/evidence/`](docs/evidence/). All hardware tests
were run over JTAG on one AS02MC04 on a powered riser, with Vivado 2025.1.

## Requirements

| ID | Requirement | How it is met | Evidence | State |
|---|---|---|---|---|
| R1 | Pinout table | [`board/pinout.csv`](board/pinout.csv) (78 signals) and the generated [docs/pinout.md](docs/pinout.md), with bank, I/O standard and sources per pin | `make lint-gen` | Done |
| R2 | Master XDC, cross-checked | [`board/as02mc04_master.xdc`](board/as02mc04_master.xdc) and per-interface fragments in `board/xdc/`; each pin cross-checked against six sources, LEDs, clocks, GTs, I2C and bank voltages confirmed on hardware | [m2_clocks.log](docs/evidence/m2_clocks.log), [m4_ibert.log](docs/evidence/m4_ibert.log), [m8_eeprom.log](docs/evidence/m8_eeprom.log) | Done |
| R3 | SFP28 25G example | [`examples/eth_sfp`](examples/eth_sfp) at 25GBASE-R: own MAC and PCS, both cages, zero frame loss in PMA loopback | [m5m6_eth25g.log](docs/evidence/m5m6_eth25g.log) | Done |
| R4 | SFP 10G example | The same design at 10GBASE-R | [m5m6_eth10g.log](docs/evidence/m5m6_eth10g.log) | Done |
| R5 | DRAM example / finding | The board has no DRAM ([hardware.md](docs/hardware.md#memory)). [`examples/board_mgmt`](examples/board_mgmt) and [`examples/jtag_axi_bridge`](examples/jtag_axi_bridge) map on-chip UltraRAM/BRAM over AXI4 | [m8_mem.log](docs/evidence/m8_mem.log), [m4b_jtag_axi.log](docs/evidence/m4b_jtag_axi.log) | Done |
| R6 | PCIe DMA example | [`examples/pcie_dma`](examples/pcie_dma): XDMA Gen3 x8, DMA to UltraRAM, registers and SYSMON on BAR 0, host script [`scripts/pcie_dma_test.py`](scripts/pcie_dma_test.py) | [m7_pcie_dma_build.log](docs/evidence/m7_pcie_dma_build.log) | Builds and simulates; host test pending |
| R7 | Further examples | [`blinky`](examples/blinky) (LEDs, clocks), [`ibert_sfp`](examples/ibert_sfp), [`board_mgmt`](examples/board_mgmt) (SYSMON, I2C EEPROMs), flash programming flow | [m2_clocks.log](docs/evidence/m2_clocks.log), [m8_sysmon.log](docs/evidence/m8_sysmon.log), [m3_flash.log](docs/evidence/m3_flash.log) | Done |
| R8 | Tcl scripts | Non-project build (`scripts/tcl/as02mc04_build.tcl`), program (`scripts/program.tcl`), flash (`scripts/flash.tcl`), hardware scan (`scripts/hw_scan.tcl`), AXI access (`scripts/tcl/as02mc04_axi.tcl`) | [m1_hw_scan.log](docs/evidence/m1_hw_scan.log), [m2_blinky_build.log](docs/evidence/m2_blinky_build.log) | Done |
| R9 | Behaviour, bugs, troubleshooting | [docs/troubleshooting.md](docs/troubleshooting.md): PCIe lanes and x4 links, PERST#, speed grade, flash fallback, openFPGALoader IDCODE, POST, GT rates, Vivado pitfalls, thermal | `make lint-links` | Done |
| R10 | Open-source repository | README, [LICENSE](LICENSE) (MIT), [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), [CHANGELOG.md](CHANGELOG.md), [ATTRIBUTION.md](ATTRIBUTION.md), issue/PR templates, Conventional Commits, CI | GitHub Actions `ci` and `commitlint` | Done |
| R11 | Non-destructive tests | `make hw-scan`, `make device-info`, `make -C tests clocks ibert jtag_axi eth10g eth25g eeprom mem sysmon`: JTAG volatile configuration only, refuses other devices on the chain | [m1_refuse_wrong_board.log](docs/evidence/m1_refuse_wrong_board.log), all `docs/evidence/` logs | Done |
| R12 | Dependencies | [docs/dependencies.md](docs/dependencies.md) | | Done |
| R13 | Board topology | [docs/hardware.md](docs/hardware.md): block diagram, clocks, GT map, banks, configuration, I2C, power; Vivado board files in `board/board_files` | [m9_board_files.log](docs/evidence/m9_board_files.log) | Done (no vendor schematic exists) |
| R14 | Attribution and licences | [ATTRIBUTION.md](ATTRIBUTION.md), [docs/sources.md](docs/sources.md), SPDX header on every source file; third-party projects used for facts only | `make lint-spdx` | Done |
| R15 | Range of sources | Blogs (controlpaths), OSS projects (Taxi, Corundum ports, as02mc04_hack, LiteX), Chinese forum (cnblogs), gists; see [docs/sources.md](docs/sources.md) | | Done |
| R16 | Hardware validation, non-destructive | Every hardware result above came from JTAG volatile configuration. The only flash write followed a verified triple backup of the factory image | [m3_flash.log](docs/evidence/m3_flash.log) | Done |
| R17 | Own SystemVerilog with AXI | All RTL in `lib/rtl` and `examples/*/rtl` is our own SystemVerilog with AXI4 / AXI4-Lite / AXI4-Stream ports, each library module with a cocotb test | `make lint-sv`, `make sim` (89 tests in CI) | Done |
| R18 | POST-safe flash image | Factory image backed up; blinky (no PCIe core, compressed, 72.9 MHz) written to flash and boots; [docs/flashing.md](docs/flashing.md) | [m3_flash.log](docs/evidence/m3_flash.log) | Done; cold-boot POST in the owner's PC still to be confirmed |
| R19 | Public repository | [github.com/yeoshuyi/AS02MC04-BSP](https://github.com/yeoshuyi/AS02MC04-BSP) | | Done |
| R20 | 10G interop with the partner NIC | Procedure for an Intel X520 in [examples/eth_sfp](examples/eth_sfp/README.md#talking-to-a-real-nic-intel-x520--any-10gbase-r-port), host tool [`scripts/eth_frames.py`](scripts/eth_frames.py) | Unit tests in `tests/py` | Procedure ready; not run (no cable fitted) |
| R21 | New Vivado GUI project | [`scripts/new_project.tcl`](scripts/new_project.tcl), `make new-project` (RTL top level or block design from the board interfaces); [docs/vivado_project.md](docs/vivado_project.md) | [m12_new_project.log](docs/evidence/m12_new_project.log) | Done |
| R22 | Linux driver for PCIe DMA, kernel bypass | [`sw/as02dma`](sw/as02dma): VFIO userspace driver for the XDMA engines (IOMMU, no-IOMMU fallback), C library and `as02dma` tool, mock card | `make test-sw` in CI (also under ASan/UBSan) | Tested against the mock; hardware test pending a slot |
| R23 | Simple GUI | [`sw/as02gui`](sw/as02gui): identity, SYSMON, LEDs and DMA throughput over the driver's Python binding | Headless GUI tests in CI | Tested against the mock; hardware test pending a slot |

## Quality criteria

| ID | Criterion | How it is met |
|---|---|---|
| C1 | Pinout correctness | At least three sources per pin where available, conflicts recorded in [pinout.md](docs/pinout.md); all used pins exercised on hardware (R2) |
| C2 | Clean scripted builds | One `make` per example, Vivado batch mode, timing met in all of them (WNS from +0.304 ns, eth_sfp at 25G, to +5.95 ns) |
| C3 | Hardware evidence | 17 logs in [`docs/evidence/`](docs/evidence/), each with the command that produced it |
| C4 | Attribution and licence hygiene | ATTRIBUTION.md, sources.md, SPDX check in CI, no third-party code copied |
| C5 | Documentation quality | README index, hardware reference, pinout, flashing, troubleshooting, per-example READMEs; links checked in CI |
| C6 | Newcomer ease of use | [Usage](README.md#usage): scan, device-info and blinky in a few commands, then flash, own design and PCIe; `make lint sim` without hardware |

## Known gaps

- **PCIe on hardware.** The bench riser provides no PCIe reference clock, so the link has not been brought up.
  Run the host procedure in [examples/pcie_dma](examples/pcie_dma/README.md#running-it-in-a-host) once the card
  is in a slot.
- **PCIe image load time.** The PCIe image takes about 180 ms to load from flash, longer than the 100 ms PCIe
  budget. Tandem PROM configuration would fix this; until then the blinky image is the recommended flash image.
- **Cold-boot POST.** The POST-safe image is written and boots from flash over JTAG, but a power-cycled POST
  in the owner's PC has not been observed yet.
- **PCIe software on hardware.** `sw/as02dma` and `sw/as02gui` are tested against a model of the card only;
  run `as02dma test` once the card is in a slot.
- **10G interop.** The X520 procedure is ready but not run, because no SFP cable connects the two cards.
