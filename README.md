<!-- SPDX-License-Identifier: MIT -->
# AS02MC04 Board Support Package

Open-source board support for the **Alibaba Cloud AS02MC04** retired FPGA NIC
(AMD/Xilinx Kintex UltraScale+ **XCKU3P-FFVB676**, 2x SFP28, PCIe Gen3 x8, QSPI flash), targeting **Vivado 2025.1**.

> Work in progress: see the [milestones](https://github.com/yeoshuyi/AS02MC04-BSP/issues?q=label%3Amilestone).

## Quick start

```bash
make hw-scan                 # find the board on your JTAG cables
make device-info             # IDCODE, DNA, config status, temperature and rails (read-only)
make -C examples/blinky      # build the bring-up design (Vivado 2025.1)
make -C tests clocks         # load it over JTAG and check clocks and bank voltages
```

## What is here

| Path | Contents |
|------|----------|
| [`board/pinout.csv`](board/pinout.csv) | Every known pin, cross-checked against six sources ([docs/pinout.md](docs/pinout.md)) |
| [`board/xdc/`](board/xdc) | Per-interface constraint fragments + [`as02mc04_master.xdc`](board/as02mc04_master.xdc) |
| [`examples/`](examples) | SystemVerilog example designs with AXI interfaces |
| [`lib/rtl/`](lib/rtl) | Reusable SystemVerilog modules with cocotb tests |
| [`scripts/`](scripts), [`tests/`](tests) | Vivado Tcl build/program flows and non-destructive hardware tests |
| [`docs/`](docs) | [dependencies](docs/dependencies.md), [troubleshooting](docs/troubleshooting.md), [sources and attribution](docs/sources.md), [evidence](docs/evidence) |

## Board at a glance

| | |
|---|---|
| FPGA | XCKU3P-FFVB676 (standard voltage, build target `-1-e`) |
| Host | PCIe Gen3 x8 edge (lane 0 on GTY X0Y7, quad 225) |
| Network | 2x SFP28 on GTY quad 227 (X0Y15, X0Y14), 156.25 MHz refclk |
| Clocks | 100 MHz LVDS system clock (E18/D18), 156.25 MHz SFP refclk, PCIe REFCLK from the slot |
| Config | 32 MiB MT25QU256 QSPI flash (1.8 V), JTAG header |
| I/O | 9 LEDs, reset button, I2C EEPROMs, SMBus. All 3.3 V (measured), HD banks 86/87 |
| Memory | No external DRAM |

## License

MIT, see [LICENSE](LICENSE). Third-party sources and attributions are listed in `docs/sources.md`.
