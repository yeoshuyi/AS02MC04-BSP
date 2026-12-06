<!-- SPDX-License-Identifier: MIT -->
# AS02MC04 Board Support Package

Open-source board support for the **Alibaba Cloud AS02MC04** retired FPGA NIC
(AMD/Xilinx Kintex UltraScale+ **XCKU3P-FFVB676**, 2x SFP28, PCIe Gen3 x8, QSPI flash), targeting **Vivado 2025.1**.

> Work in progress: see the [milestones](https://github.com/yeoshuyi/AS02MC04-BSP/issues?q=label%3Amilestone).

## Quick start

```bash
make hw-scan       # find the board on your JTAG cables
make device-info   # IDCODE, DNA, config status, temperature and rails (read-only)
```

See [docs/dependencies.md](docs/dependencies.md) and [docs/troubleshooting.md](docs/troubleshooting.md).

## License

MIT, see [LICENSE](LICENSE). Third-party sources and attributions are listed in `docs/sources.md`.
