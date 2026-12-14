<!-- SPDX-License-Identifier: MIT -->
# pcie_dma: PCIe Gen3 x8 DMA to on-chip memory, with 10G Ethernet test ports

A PCIe endpoint built on AMD's DMA/Bridge Subsystem for PCI Express (XDMA). The host moves data into and
out of 512 KiB of UltraRAM through the DMA engine, and reaches a register block, SYSMON and two 10GBASE-R Ethernet test ports (one per SFP cage) through
BAR 0.
The card enumerates as `10ee:9038`, so AMD's open-source [dma_ip_drivers] XDMA driver binds to it
without changes.

```
 PCIe Gen3 x8 ─▶ xdma_0 ─AXI4 256-bit @ 250 MHz─▶ bsp_axi4_ram (512 KiB UltraRAM)   DMA: card addresses 0x0..0x7FFFF
                        └AXI4-Lite (BAR 0)────▶ bsp_axil_demux ─▶ pcie_dma_regs  0x0000
                                                             ├▶ bsp_axil_drp ─▶ SYSMONE4  0x1000
                                                             └▶ eth_sfp_ports (SFP0, SFP1) 0x2000
```

| Module | Role |
|---|---|
| [`ip/xdma_0.tcl`](ip/xdma_0.tcl) | XDMA configuration, including the lane order of this board |
| [`bsp_axi4_ram`](../../lib/rtl/bsp_axi4_ram.sv) | AXI4 slave, 256-bit, UltraRAM |
| [`bsp_axil_demux`](../../lib/rtl/bsp_axil_demux.sv), [`bsp_axil_drp`](../../lib/rtl/bsp_axil_drp.sv) | BAR 0 address decoding and SYSMON access |
| [`pcie_dma_regs`](rtl/pcie_dma_regs.sv) | ID, scratch, LEDs, link status, 250 MHz cycle counter (register map in the file header) |
| [`eth_sfp_ports`](../eth_sfp/rtl/eth_sfp_ports.sv) | the eth_sfp example's MAC, PCS, test frame generator and checker for both cages, 10G build; same register map as [eth_sfp](../eth_sfp/rtl/eth_sfp_regs.sv) |

Version 1.1 added the Ethernet ports; the version register tells software which design it talks to.

## Build

```bash
make            # -> build/as02mc04_pcie_dma.bit
make sim        # cocotb test of the register block (the library modules are tested in lib/tb)
```

## Lane order

The edge connector's lane 0 goes to GTY X0Y7, the top channel of quad 225, and lane 7 to X0Y0. The XDMA
default puts lane 0 on the lowest channel. To match the board, `ip/xdma_0.tcl` selects quad 225 with
lane order `Top`. Choosing the quad is only possible after setting `mode_selection Advanced` and
`en_gt_selection true`, otherwise the IP silently keeps quad 227 (the SFP quad).

## Running it in a host

The bitstream must be in the FPGA before the host enumerates the bus. There are two ways to do that:

1. **Program over JTAG, then rescan.** Load the bitstream with `make program`. Then run
   `echo 1 | sudo tee /sys/bus/pci/rescan` (or warm-reboot the host). Some hosts only see a new card after a
   reboot. The card loses its configuration when the slot loses power.
2. **Boot from flash.** Write the image with `make flash FLASH_BACKUP=<backup.bin>`; see
   [docs/flashing.md](../../docs/flashing.md). The PCIe CEM spec gives the card about 100 ms from power-up to be
   ready. This compressed image is 6.6 MB; at the BSP's 72.9 MHz x4 configuration clock (about 36 MB/s) it
   loads in about 180 ms, so a host that probes the slot strictly on time may miss it at a cold boot. Most
   hosts allow more time; if yours does not, enumerate the card with a warm reboot (see
   [docs/troubleshooting.md](../../docs/troubleshooting.md)). Tandem PROM configuration would meet the
   budget and is left as future work.

Then:

```bash
lspci -d 10ee: -vv | grep -E "^[0-9a-f]|LnkSta:"     # Speed 8GT/s; Width x4 in the host tried so far
git clone https://github.com/Xilinx/dma_ip_drivers && cd dma_ip_drivers/XDMA/linux-kernel/xdma
make && sudo insmod xdma.ko                         # creates /dev/xdma0_user, _h2c_0, _c2h_0, ...
sudo scripts/pcie_dma_test.py                      # from this repository
```

For kernel bypass (no out-of-tree module, card bound to `vfio-pci`), use [`sw/as02dma`](../../sw/as02dma)
instead: `as02dma test` runs the same checks from userspace.

`scripts/pcie_dma_test.py` runs these checks:

- The register identity and scratch register, and the link-up bit.
- SYSMON temperature and VCCINT through BAR 0.
- Write and read-back of the whole 512 KiB over DMA, with the throughput for each direction.
- Unaligned and random-length DMA transfers.

It prints `PASS: pcie_dma` when every check passes.

## Ethernet ports

The register block at BAR 0 offset 0x2000 is the eth_sfp register map: generator enable, transceiver
loopback and polarity, block lock and SFP status, and frame counters per cage. The browser interface
[`sw/as02web`](../../sw/as02web) uses it for a loopback self-test and for a test against a NIC in the
host. Measured with an Intel X520 on SFP0 ([log](../../docs/evidence/pcie_eth_x520.log)):

- Loopback on both cages at 60, 1514 and 9000-byte frames: every frame received intact, at 10.0 Gb/s on
  the wire for 1514 and 9000 bytes and 9.5 Gb/s for 60 bytes (the MAC starts each frame on an 8-byte
  boundary, which costs 4 bytes per minimum-size frame).
- Card to X520 at 1514 and 9000 bytes: every frame counted by the NIC, no errors. At 60 bytes (14.2 M
  frames/s) the X520 in a virtual machine drops frames without counting them, so that size cannot be
  checked this way.
- X520 to card: 100,000 frames at each size, all received good.

## Notes

- **Throughput.** `bsp_axi4_ram` takes two cycles per read beat, so card-to-host DMA tops out near 4 GB/s
  (8 GB/s for writes). That is less than Gen3 x8 can carry (about 7.9 GB/s), but enough to verify the link. For
  full speed, replace the RAM with a pipelined memory or a streaming design.
- **Hardware result.** In an Intel Core i7-8700K host the link trains at 8 GT/s x4 and `as02dma test`
  passes, at 2.6 GB/s host to card and 2.3 GB/s card to host. The x4 width matches what others report for
  this card. [docs/pcie_bringup.md](../../docs/pcie_bringup.md) covers the bring-up, including a host
  problem that made every BAR read return all ones.
- **Interrupts.** No user interrupts are used (`usr_irq_req` is tied low). The driver's DMA completion
  interrupts work as usual.

[dma_ip_drivers]: https://github.com/Xilinx/dma_ip_drivers
