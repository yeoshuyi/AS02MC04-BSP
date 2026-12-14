<!-- SPDX-License-Identifier: MIT -->
# Troubleshooting and known behaviour

Board-specific quirks and the fixes we found. Each entry says whether we saw it ourselves (*observed*) or
someone else did (*reported*, with the source).

## JTAG

### "Reading intermittently wrong data from core" with the factory image
*Observed.* The factory image contains debug cores on the BSCAN user chains (`XSDB_USER_BSCAN = 1,3`) that do not answer correctly.
`refresh_hw_device` then fails with `[Xicom 50-38]` / `[Labtools 27-3176]`. This happens even at 3 MHz TCK, so it is not a signal-integrity issue.
Configuration, eFUSE and SYSMON registers are still read correctly. `scripts/tcl/as02mc04_hw.tcl` treats this as a warning.
It disappears once one of our own bitstreams is loaded.

### openFPGALoader reads a wrong IDCODE
*Observed.* `openFPGALoader -c digilent_hs2 --detect` returned `0x03fa39fa` on the same cable where Vivado reads `0x04A63093`, and lowering the frequency did not help.
Use Vivado hw_server (all scripts here do). openFPGALoader lists the board as `alibaba_u3p`, so its expected cable or pinout may differ from ours.

## Device identity

### Speed grade: -1 or -2?
*Reported conflict.* `as02mc04_hack` board files use `xcku3p-ffvb676-2-e`. A DNA lookup in [Chester Gillon's notes](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c) reports **1E**,
and Corundum/Taxi ports use `-1-e`. The speed grade is not in a JTAG-readable register. Run `make device-info`, then enter the DNA in
[AMD Device Lookup](https://2dbarcode.xilinx.com/scan). This BSP targets `xcku3p-ffvb676-1-e`, which is safe on both grades.
*Observed:* VCCINT = 0.850 V, so this is a standard part, not a -1L/-2L low-voltage part.

## I/O standards

### LVCMOS18 vs LVCMOS33 on the LEDs, button, SFP sideband and I2C
*Observed.* The `as02mc04_hack` board files declare these pins LVCMOS18, while Taxi and the Corundum ports use LVCMOS33.
They sit in HD banks 86 and 87, and SYSMON measured VCCO = 3.28 V on both
([evidence](evidence/m2_clocks.log)). Use LVCMOS33. `board/pinout.csv` and the generated XDC already do.

### Only one bank VCCO per SYSMON quadrant
*Observed.* Asking SYSMONE4 to monitor VCCO of banks 86 and 65 (or 87 and 67) at the same time fails DRC AVAL-208 at
`write_bitstream`. Monitor one bank per quadrant. A SYSMONE4 with no connected outputs is also removed by
`opt_design` unless it is marked `DONT_TOUCH`.

## Clocks

### PCIe reference clock missing on a bench riser
*Observed.* REFCLK (T7/T6) comes from the host slot. On a powered riser without a host, the frequency counter on that
input reads a few MHz of noise rather than 100 MHz. That is expected and not a board fault.

### PCIe reference clock reads about 0.25 % low in a host
*Observed.* In a host slot the reference read 99.769 MHz. Many hosts enable spread-spectrum clocking,
which the PCIe CEM spec allows as a down-spread of up to 0.5 % on top of ±300 ppm, so a 1 s average sits
low. `make -C tests clocks` checks the PCIe reference against that window, widened by its 1000 ppm
measurement margin.

## Flash

### Flash readback differs between reads
*Observed.* Five full readbacks of the 32 MiB flash over JTAG (Vivado indirect programming) gave five different files:
- At 15 MHz TCK, each read contained at most one short corrupted burst (0, 102 and 330 bytes).
- At 6 MHz, about 150 kB per read was wrong.

This was reproducible, and, oddly, the slower clock was worse. A per-byte 2-of-3 vote over the 15 MHz reads gave a
consistent image ([evidence](evidence/m3_flash.log)). Always take three readbacks and use `scripts/flash_vote.py`.
Programming is protected by Vivado's verify pass.

### Factory image never falls back
*Observed and reported.* The flash holds two factory bitstreams (`0x50` and `0x1001050`). Neither sets WBSTAR or
issues IPROG, so the second is never loaded. Erasing only the first image therefore does not "boot the backup".
It leaves the board unconfigured until JTAG or a new image is used.

### Host fails POST with the card installed
*Reported by the board owner (factory image).* See [flashing.md](flashing.md#why-a-host-can-fail-post-with-the-factory-image).
Writing the BSP's POST-safe image (blinky, no PCIe core) to flash is the recommended first step.

## Transceivers

### IBERT refuses 25.78125 Gb/s with the 156.25 MHz reference
*Observed.* The IBERT UltraScale GTY wizard rejects `C_PROTOCOL_REFCLK_FREQUENCY_1 = 156.25` at 25.78125 Gb/s. It
accepts 10.3125 and 25.0 Gb/s. Use 25.0 Gb/s for IBERT. Ethernet designs use the transceiver wizard, which supports
the fractional-N QPLL setting.

### IBERT design fails timing by ~3 ns
*Observed.* The paths are RXOUTCLK/TXOUTCLK → `clk_100m` inside the IBERT core. Declare the system clock and the SFP
reference clock as asynchronous clock groups, as `examples/ibert_sfp/ibert_sfp.xdc` does.

### The transceiver wizard rejects 25.78125 Gb/s with the 156.25 MHz reference
*Observed.* `gtwizard_ultrascale` reports no valid QPLL setting when the line rate and reference clock are set
together. 25.78125 Gb/s is 156.25 MHz × 165, which needs a feedback divider of 82.5 (fractional-N). Set the line
rate first, then `TX/RX_QPLL_FRACN_NUMERATOR = 8388608` (0.5 × 2^24), then the reference clock, as
`examples/eth_sfp/ip/gt_sfp.tcl` does.

## Vivado

### `foreach` in an XDC file
*Observed.* XDC files accept only a subset of Tcl: `foreach` and `proc` are rejected. Write one constraint per line,
or move loops into a Tcl constraints file read with `read_xdc -unmanaged`.

### "Protocol 'AXI4-Lite' does not support bursts"
*Observed.* `create_hw_axi_txn -len N` with N > 1 fails on a JTAG-to-AXI master configured for AXI4-Lite.
`bsp::axi::use` reads the master's `PROTOCOL` and makes `bsp::axi::read/write` split into single beats.

### "Problem parsing board file" with no further detail
*Observed* while writing `board/board_files`. Vivado's board parser rejects a `chip` component for an I2C
interface unless it has `sub_type="mux"`, which is what AMD's own boards use for I2C buses. The message
names no line, so check a new board file by removing interfaces until it loads. `make -C tests board_files`
checks ours.

## PCIe

### XDMA ignores the quad selection and uses quad 227
*Observed.* In the XDMA (and PCIe4) IP, `select_quad` is a disabled parameter until `mode_selection Advanced`
and `en_gt_selection true` are set. Vivado ignores the change with only a warning (IP_Flow 19-3374), and the
core lands on the SFP quad. `examples/pcie_dma/ip/xdma_0.tcl` sets both first.

### Link trains at x4, x1 or not at all
*Reported* ([fox_charon](https://www.cnblogs.com/foxcharon/p/23519658),
[Chester Gillon](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c)). Edge lane 0 is on GTY
X0Y7, the top channel of quad 225, so the IP needs lane order `Top`. With the default order the lanes are
reversed. PCIe lane reversal then usually gives a degraded width or no link. Some hosts' slots or risers also
carry only x4. Check with `lspci -vv` (`LnkSta`).

### BAR reads return 0xFFFFFFFF although the link is up
*Observed.* The card enumerates and `lspci` shows its BARs, but every BAR read returns all ones. Check the
memory window of the root port above the card: `setpci -s <root port> MEMORY_BASE MEMORY_LIMIT`. A base
above the limit (for example `fff0` and `0000`) means the window is closed and the root port does not
forward the reads. Write back the window the kernel assigned, which `lspci -vv` on the root port shows as
"Memory behind bridge". [pcie_bringup.md](pcie_bringup.md) has the full diagnosis.

### "BUFG_GT I pin should not be driven by another BUFG_GT" (DRC REQP-1849)
*Observed.* The XDMA core buffers `sys_clk` with its own BUFG_GT. Connect `IBUFDS_GTE4.ODIV2` straight to
`sys_clk`, without a BUFG_GT of your own.

### The card is not found after loading a bitstream over JTAG
The host enumerates PCIe at boot. After `make program`, run `echo 1 | sudo tee /sys/bus/pci/rescan`, or
warm-reboot. A configuration loaded over JTAG usually survives a warm reboot (the slot stays powered),
but not a power cycle. PERST# (A9) resets the PCIe core only; it does not reconfigure the FPGA.

## Thermal

### The card runs hot on a bench
The passive heatsink is designed for server airflow. On an open bench, use a fan for long transceiver
tests. `make device-info` and `make -C tests sysmon` fail when the die is above 85 °C, and every BSP
bitstream enables over-temperature shutdown (`board/xdc/config.xdc`).

