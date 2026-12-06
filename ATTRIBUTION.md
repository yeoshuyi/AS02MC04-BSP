<!-- SPDX-License-Identifier: MIT -->
# Attribution

There is no vendor schematic or manual for the AS02MC04. This BSP stands on the work of the
people who reverse-engineered the card and published what they found. This page credits each of
them and says what we took from their work.

- **Facts are cross-checked and cited.** Pin numbers, clock frequencies and observed board
  behaviour are facts. Each one is checked against several sources and, where we could, against
  our own measurements in [`docs/evidence/`](docs/evidence). When a measurement disagrees with a
  source, the measurement wins and the conflict is written down.
- **No code is copied** from any project whose licence does not allow it. In practice no
  third-party code is copied at all.
- **Taxi and Corundum are reference only.** All example RTL in this repository is our own,
  written from scratch.

The short source keys used in [`board/pinout.csv`](board/pinout.csv) and
[`docs/pinout.md`](docs/pinout.md) (`taxi`, `tifer`, `chester`, ...) are defined in
[`docs/sources.md`](docs/sources.md).

## Board reverse-engineering

### [fpganinja/taxi](https://github.com/fpganinja/taxi)

- **Author:** Alex Forencich ([@alexforencich](https://github.com/alexforencich))
- **Licence:** CERN-OHL-S-2.0
- **What we used:**
  - The AS02MC04 board constraints in
    [`src/cndm/board/AS02MC04`](https://github.com/fpganinja/taxi/tree/master/src/cndm/board/AS02MC04)
    as the primary reference for pins, board designators (DS2-DS9, SW1, Y1/Y2, U4/U10/U12) and
    the I2C device map.
  - PCIe quad selection (quads 224/225, lane 0 on X0Y7).
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `taxi`),
  [`docs/pinout.md`](docs/pinout.md), [`board/xdc/`](board/xdc). Facts only; no files are copied.

### [TiferKing/as02mc04_hack](https://github.com/TiferKing/as02mc04_hack)

- **Author:** Tifer King ([@TiferKing](https://github.com/TiferKing)). Also available as the
  [Hello-FPGA/as02mc04_hack](https://github.com/Hello-FPGA/as02mc04_hack) fork and the
  [GitCode mirror](https://gitcode.com/zcttxxr/as02mc04_hack).
- **Licence:** MIT, Copyright (c) 2025 Tifer King
- **What we used:**
  - Vivado board files (`part0_pins.xml`) and the signal names in them.
  - The board photo, as a reference for parts and designators.
  - Its I/O standard (LVCMOS18) was **disproved** by our measurement: SYSMON reads 3.28 V VCCO on
    HD banks 86 and 87, so this BSP uses LVCMOS33.
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `tifer`),
  [`docs/pinout.md`](docs/pinout.md#verified-on-hardware),
  [`docs/troubleshooting.md`](docs/troubleshooting.md#lvcmos18-vs-lvcmos33-on-the-leds-button-sfp-sideband-and-i2c).

### [Notes about Alibaba Cloud AS02MC04 NIC Card](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c)

- **Author:** Chester Gillon ([@Chester-Gillon](https://github.com/Chester-Gillon))
- **Licence:** none stated
- **What we used:**
  - Speed grade from a DNA lookup, and the QSPI flash part.
  - PCIe enumeration and lane-reversal findings, and the PERST# discussion.
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `chester`),
  [`docs/troubleshooting.md`](docs/troubleshooting.md),
  [`docs/flashing.md`](docs/flashing.md#why-a-host-can-fail-post-with-the-factory-image).
  Facts only.

### [dkozel/Alibaba-Cloud-FPGA](https://github.com/dkozel/Alibaba-Cloud-FPGA)

- **Maintainer:** Derek Kozel ([@dkozel](https://github.com/dkozel))
- **Licence:** none stated for the repository; `external-docs/` is MIT, Copyright (c) 2025 Tifer King
- **What we used:**
  - A collection of notes and links on the card, including a mirror of Chester Gillon's constraints.
  - LiteX notes.
- **Where it shows up here:** [`docs/sources.md`](docs/sources.md), as a pointer to further reading.

### [Cupiad/Alibaba-AS02MC04](https://github.com/Cupiad/Alibaba-AS02MC04)

- **Author:** [@Cupiad](https://github.com/Cupiad)
- **Licence:** none stated
- **What we used:**
  - JTAG programming notes.
  - Its constraints, as a cross-check. Every line of its XDC is commented out, so it is not
    counted towards "agreed" in the pinout.
- **Where it shows up here:** [`docs/sources.md`](docs/sources.md) (source key `cupiad`). Facts only.

## NIC ports

### [quake0day/alibaba-as02mc04-corundum](https://github.com/quake0day/alibaba-as02mc04-corundum)

- **Author:** Si Chen ([@quake0day](https://github.com/quake0day))
- **Licence:** none stated
- **What we used:**
  - Its Corundum mqnic port, with 2x10G SFP verified port-to-port, as a cross-check for the pin
    list and GT placement.
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `quake0day`),
  [`docs/pinout.md`](docs/pinout.md). Facts only.

### [jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA](https://github.com/jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA)

- **Author:** [@jyohukuchan](https://github.com/jyohukuchan)
- **Licence:** BSD-2-Clause (per its `LICENSE` file), Copyright (c) 2026 jyohukuchan
- **What we used:**
  - Native 25GbE results (verified against a ConnectX-4), which confirm the SFP28 lanes run at 25G.
  - Its constraints, as a cross-check for the pin list.
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `jyohukuchan`),
  [`docs/pinout.md`](docs/pinout.md). Facts only.

### [OneB1ank/pcileech-as02-3p](https://github.com/OneB1ank/pcileech-as02-3p)

- **Author:** HChai ([@OneB1ank](https://github.com/OneB1ank))
- **Licence:** GPL-3.0
- **What we used:**
  - Its constraints, as a cross-check. They derive from Taxi, so they are not an independent source
    for pins that Taxi leaves commented out.
- **Where it shows up here:** [`board/pinout.csv`](board/pinout.csv) (source key `oneb1ank`),
  [`docs/pinout.md`](docs/pinout.md). Facts only.

### [corundum/corundum](https://github.com/corundum/corundum)

- **Authors:** Alex Forencich ([@alexforencich](https://github.com/alexforencich)) et al.
- **Licence:** BSD-2-Clause, Copyright (c) The Regents of the University of California (some
  components carry their own licences)
- **What we used:**
  - Background on open-source NIC architecture, which the AS02MC04 ports above are built on.
- **Where it shows up here:** [`README.md`](README.md#examples). Reference only; no code is copied.

## Articles

### [AS02MC04 (Alibaba Cloud) Kintex UltraScale+ NIC](https://www.controlpaths.com/2026/01/18/as02mc04-kintex-ultrascale-plus/)

- **Author:** P. Trujillo, [controlpaths.com](https://www.controlpaths.com/) (2026-01-18)
- **Licence:** none stated, copyright of the author
- **What we used:**
  - SFP GT placement (GTYE4 X0Y15 and X0Y14) and the shared QPLL0.
  - The GT loopback method.
- **Where it shows up here:** [`docs/pinout.md`](docs/pinout.md#sfp28-transceivers-quad-227),
  [`board/xdc/sfp_gt.xdc`](board/xdc/sfp_gt.xdc).

### [fox_charon on cnblogs](https://www.cnblogs.com/foxcharon/p/23519658) (Chinese)

- **Author:** fox_charon ([cnblogs](https://www.cnblogs.com/foxcharon/))
- **Licence:** none stated, copyright of the author
- **What we used:**
  - The factory flash layout: two images at 0x50 and 0x1001050, WBSTAR = 0 and no IPROG, so
    there is no fallback. Our own flash backup confirms it.
  - PCIe link-width findings.
- **Where it shows up here:** [`docs/flashing.md`](docs/flashing.md#factory-flash-layout-observed),
  [`docs/troubleshooting.md`](docs/troubleshooting.md#factory-image-never-falls-back).

## Tools and community

### [litex-hub/litex-boards issue #705](https://github.com/litex-hub/litex-boards/issues/705)

- **Opened by:** Derek Kozel ([@dkozel](https://github.com/dkozel))
- **Licence:** n/a (discussion)
- **What we used:**
  - The discussion on LiteX support for the AS02MC04.
- **Where it shows up here:** [`docs/sources.md`](docs/sources.md).

### [openFPGALoader](https://github.com/trabucayre/openFPGALoader)

- **Maintainer:** Gwenhael Goavec-Merou ([@trabucayre](https://github.com/trabucayre))
- **Licence:** Apache-2.0
- **What we used:**
  - Its [board list](https://trabucayre.github.io/openFPGALoader/compatibility/board.html), which
    names this card `alibaba_u3p`.
- **Where it shows up here:** [`docs/dependencies.md`](docs/dependencies.md),
  [`docs/troubleshooting.md`](docs/troubleshooting.md#openfpgaloader-reads-a-wrong-idcode).

### AMD documentation

- **Publisher:** AMD (formerly Xilinx)
- **Licence:** AMD documentation, used as reference
- **What we used:**
  - UG570 (UltraScale Architecture Configuration): mode pins, flash configuration.
  - UG580 (UltraScale Architecture SYSMON): VUSER inputs and ranges.
  - DS922 (Kintex UltraScale+ DC and AC Switching Characteristics): supply ranges.
- **Where it shows up here:** [`tests/device_info.tcl`](tests/device_info.tcl),
  [`tests/clocks.tcl`](tests/clocks.tcl), [`docs/flashing.md`](docs/flashing.md).

## Summary

| Source | Licence | Used for |
|--------|---------|----------|
| [fpganinja/taxi](https://github.com/fpganinja/taxi) | CERN-OHL-S-2.0 | Primary pin, designator and I2C-map reference; PCIe quad selection |
| [TiferKing/as02mc04_hack](https://github.com/TiferKing/as02mc04_hack) | MIT | Vivado board files, signal names, board photo |
| [Chester Gillon's notes](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c) | none stated | Speed grade, QSPI part, PCIe enumeration, PERST# |
| [dkozel/Alibaba-Cloud-FPGA](https://github.com/dkozel/Alibaba-Cloud-FPGA) | none stated (external-docs: MIT) | Collection of notes, LiteX notes |
| [Cupiad/Alibaba-AS02MC04](https://github.com/Cupiad/Alibaba-AS02MC04) | none stated | JTAG notes, constraints cross-check |
| [quake0day/alibaba-as02mc04-corundum](https://github.com/quake0day/alibaba-as02mc04-corundum) | none stated | Corundum port, 2x10G verified |
| [jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA](https://github.com/jyohukuchan/Alibaba-XCKU3P-FPGA-25G-and-RDMA) | BSD-2-Clause | Native 25GbE results |
| [OneB1ank/pcileech-as02-3p](https://github.com/OneB1ank/pcileech-as02-3p) | GPL-3.0 | Constraints cross-check |
| [corundum/corundum](https://github.com/corundum/corundum) | BSD-2-Clause | NIC architecture background |
| [controlpaths.com article](https://www.controlpaths.com/2026/01/18/as02mc04-kintex-ultrascale-plus/) | none stated | SFP GT placement, shared QPLL0, GT loopback |
| [fox_charon on cnblogs](https://www.cnblogs.com/foxcharon/p/23519658) | none stated | Factory flash layout, PCIe width |
| [litex-boards #705](https://github.com/litex-hub/litex-boards/issues/705) | n/a | LiteX support discussion |
| [openFPGALoader](https://github.com/trabucayre/openFPGALoader) | Apache-2.0 | Board name `alibaba_u3p` |
| AMD UG570, UG580, DS922 | AMD documentation | Configuration, SYSMON, supply ranges |

## Missing someone?

If this BSP uses your work and you are not credited here, or a credit is wrong, please
[open an issue](https://github.com/yeoshuyi/AS02MC04-BSP/issues) or send a pull request that
updates this page and [`docs/sources.md`](docs/sources.md).
