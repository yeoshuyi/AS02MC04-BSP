<!-- SPDX-License-Identifier: MIT -->
# Sources and attribution

Credits, authors and licences for every project and article are on the [Attribution](../ATTRIBUTION.md) page. This page is the technical source-key table for the pinout.

This BSP builds on community reverse-engineering of the AS02MC04. No vendor schematic or manual exists.
Every source is listed below with its licence and how we use it. Pin numbers, clock frequencies and
observed board behaviour are treated as facts. Each one is cross-checked and cited, and nothing is
copied verbatim unless the licence allows it.

## Source keys used in `board/pinout.csv` and `docs/pinout.md`

| Key | Source | Licence | How it is used here |
|-----|--------|---------|---------------------|
| `taxi` | [fpganinja/taxi](https://github.com/fpganinja/taxi), `src/cndm/board/AS02MC04/fpga/syn/*.xdc`, by Alex Forencich | CERN-OHL-S-2.0 | Reference only: pin facts, board designators (DS2–DS9, SW1, Y1/Y2, U4/U10/U12), I2C device map, PCIe quad selection. No files are copied. |
| `tifer` | [TiferKing/as02mc04_hack](https://github.com/TiferKing/as02mc04_hack) ([Hello-FPGA fork](https://github.com/Hello-FPGA/as02mc04_hack), [GitCode mirror](https://gitcode.com/zcttxxr/as02mc04_hack)), Vivado board files `part0_pins.xml` | MIT, © 2025 Tifer King | Pin facts and signal names. The I/O standards it gives (LVCMOS18) disagree with all other sources; see [pinout.md](pinout.md). |
| `chester` | [Chester Gillon, "Notes about Alibaba Cloud AS02MC04 NIC Card"](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c), constraints mirrored in [dkozel/Alibaba-Cloud-FPGA](https://github.com/dkozel/Alibaba-Cloud-FPGA/tree/main/external-docs/Chester-Gillon) | not stated | Facts only: clock pins, LEDs, QSPI flash part, PCIe enumeration behaviour, speed grade from DNA. |
| `cupiad` | [Cupiad/Alibaba-AS02MC04](https://github.com/Cupiad/Alibaba-AS02MC04) | none | Facts only. Its XDC has every line commented out, so it is not counted towards "agreed". |
| `quake0day` | [quake0day/alibaba-as02mc04-corundum](https://github.com/quake0day/alibaba-as02mc04-corundum) | none | Facts only: Corundum mqnic port, 2x10G SFP verified. |
| `jyohukuchan` | [jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA](https://github.com/jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA) | BSD-2-Clause (`LICENSE` file) | Facts only: native 25GbE verified against a ConnectX-4. |
| `oneb1ank` | [OneB1ank/pcileech-as02-3p](https://github.com/OneB1ank/pcileech-as02-3p) | GPL-3.0 | Facts only. Its constraints derive from Taxi, so it is not an independent source for the commented-out pins. |

## Other references

| Source | Licence | Used for |
|--------|---------|----------|
| [controlpaths.com, "AS02MC04 (Alibaba Cloud) Kintex UltraScale+ NIC"](https://www.controlpaths.com/2026/01/18/as02mc04-kintex-ultrascale-plus/) (2026-01-18) | © ControlPaths | SFP GT placement (X0Y15/X0Y14, shared QPLL0), GT loopback method |
| [fox_charon, cnblogs (Chinese)](https://www.cnblogs.com/foxcharon/p/23519658) | © author | Factory flash layout (two images, at 0x50 and 0x1001050, WBSTAR=0, no IPROG), PCIe width/bifurcation findings |
| [dkozel/Alibaba-Cloud-FPGA](https://github.com/dkozel/Alibaba-Cloud-FPGA) | none (external-docs: MIT, Tifer King) | Collection of notes, LiteX notes |
| [litex-hub/litex-boards #705](https://github.com/litex-hub/litex-boards/issues/705) | n/a | LiteX support discussion |
| [openFPGALoader board list](https://trabucayre.github.io/openFPGALoader/compatibility/board.html) | Apache-2.0 | Board name `alibaba_u3p` |
| [corundum/corundum](https://github.com/corundum/corundum) | BSD-2-Clause / mixed | Background for the NIC ports |
| AMD UG570 (UltraScale configuration), UG580 (SYSMON), DS922 (Kintex UltraScale+ DC/AC) | AMD documentation | Mode pins, SYSMON VUSER, supply ranges |

## Our own measurements

Results measured on our board are recorded in [`docs/evidence/`](evidence/), with the command that produced each one.
When our measurement disagrees with a source, the measurement wins and the conflict is noted in
[troubleshooting.md](troubleshooting.md) or [pinout.md](pinout.md).
