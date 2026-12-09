<!-- SPDX-License-Identifier: MIT -->
# Dependencies

## Required

| Tool | Version tested | Why |
|------|----------------|-----|
| AMD Vivado ML (Standard / free edition) | **2025.1** | Synthesis, implementation, hardware manager. The XCKU3P is covered by the free edition. |
| Vivado cable drivers | bundled with 2025.1 | Digilent/Xilinx JTAG cables. Install with `<Vivado>/data/xicom/cable_drivers/lin64/install_script/install_drivers/install_drivers` as root. |
| GNU Make, Bash | any recent | Entry points (`make hw-scan`, `make -C examples/...`) |
| Python 3 | ≥ 3.10 | Helper scripts (`scripts/*.py`) |
| tclsh | 8.6 | `make lint-tcl` (syntax check without Vivado) |

## Optional

| Tool | Version tested | Why |
|------|----------------|-----|
| Verilator | 5.x | `make lint-sv` (SystemVerilog lint), simulation |
| cocotb + Verilator (or Icarus Verilog with `SIM=icarus`) | cocotb 2.x, see `requirements-sim.txt` | RTL unit tests (`make sim`) |
| C11 compiler (gcc or clang), Linux headers | distro | `sw/as02dma` driver (`make test-sw`) |
| Tk for Python (`python3-tk`), `xvfb` | distro | `sw/as02gui` and its headless tests |
| OSS CAD Suite | 2026 nightly | Verilator, Icarus, Yosys, slang in one bundle |
| openFPGALoader | ≥ 0.13 | Alternative programmer (board name `alibaba_u3p`). See the [IDCODE caveat](troubleshooting.md#openfpgaloader-reads-a-wrong-idcode). |
| `pciutils`, `ethtool`, `iperf3` | distro | PCIe and Ethernet host-side tests |
| `dma_ip_drivers` (AMD, XDMA) | master | Host driver for the PCIe DMA example |

## Hardware

| Item | Notes |
|------|-------|
| AS02MC04 card | Marked `AS02MC04 VER.B` on the PCB. XCKU3P-FFVB676, standard-voltage part (VCCINT measured 0.850 V). |
| JTAG cable | Any Vivado-supported cable on the 2.54 mm JTAG header. Tested: Digilent JTAG-SMT2/HS2-class (FT232H). |
| Power | For bench use, a PCIe riser/extender that supplies 12 V / 3.3 V without a host. Otherwise any PCIe x8/x16 slot. |
| SFP/SFP28 modules or DAC cables | For the Ethernet examples. Partner NIC for interop: Intel X520 (82599ES, 10G SFP+); the interop test has not been run yet. |

## Reference environment (this repo's CI/bench)

- Ubuntu 24.04.5 LTS, kernel 6.8
- Vivado v2025.1 (64-bit), Verilator 5.051, Yosys 0.67
