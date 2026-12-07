<!-- SPDX-License-Identifier: MIT -->
# Flashing the AS02MC04

The FPGA boots from a Micron MT25QU256 QSPI flash (32 MiB, 1.8 V) in Master SPI mode (mode pins
`M[2:0] = 001`, shown by `make device-info`). JTAG works whatever the flash holds, so a bad image can't
brick the board: load a bitstream over JTAG and write the flash again.

All commands use Vivado 2025.1 over JTAG. Vivado reaches the flash through a small "JTAG to SPI"
bitstream that it loads first, so every flash operation replaces whatever design is running.

## 1. Back up the factory image first

The factory image is Alibaba's and can't be downloaded anywhere, so keep your own copy. Don't trust a
single readback: on our board, individual JTAG readbacks sometimes contained a short corrupted burst
(see [troubleshooting](troubleshooting.md#flash-readback-differs-between-reads)). Read three times and
let `flash_vote.py` take the majority:

```bash
for n in 1 2 3; do make flash-backup FLASH_BACKUP=~/as02mc04_flash_$n.bin; done   # ~2 min each at 15 MHz TCK
python3 scripts/flash_vote.py ~/as02mc04_factory.bin ~/as02mc04_flash_{1,2,3}.bin
python3 scripts/analyze_flash.py ~/as02mc04_factory.bin   # lists the bitstreams inside
```

`flash_vote.py` writes nothing if any byte lacks a majority; take more readbacks if that happens. Our
voted backup has sha256 `2c5bd713…92f28c10`. Yours may differ if your card shipped with a different
factory image.

Do not publish the backup. It is the vendor's bitstream.

## 2. Build and write a flash image

```bash
make -C examples/blinky flash-image                       # -> examples/blinky/build/as02mc04_blinky.mcs
make -C examples/blinky flash FLASH_BACKUP=~/as02mc04_factory.bin
make flash-boot                                           # reconfigure from flash, check DONE / USR_ACCESS
```

`flash` refuses to run unless `FLASH_BACKUP` points at a full 32 MiB backup. It erases only the sectors
the image covers, then programs and verifies; factory image 1 at `0x01001050` is left in place.
`flash-boot` issues a JTAG `JPROGRAM`, which reboots the FPGA from flash just like a power cycle, so you
can test the new image without touching the PC. The `USR_ACCESS` value it prints is the build timestamp
of the image that booted.

On our board the 4.4 MB blinky image took 116 s to erase, program and verify, then booted with the
expected `USR_ACCESS` ([evidence](evidence/m3_flash.log)).

To use your own design, include `board/xdc/config.xdc` (SPIx4, 4-byte addressing, compression, 72.9 MHz
configuration clock) and package it with
`vivado -mode batch -source scripts/make_flash_image.tcl -tclargs <design.bit> <design.mcs>`.

## 3. Restore the factory image

```bash
JTAG_FREQ=15000000 vivado -mode batch -source scripts/flash.tcl -tclargs restore ~/as02mc04_factory.bin ~/as02mc04_factory.bin
```

This erases the whole device (several minutes), then writes and verifies the backup. We haven't needed
to run a restore on our board yet.

## Factory flash layout (observed)

| Offset | Content |
|--------|---------|
| `0x00000050` | Bitstream 0 (XCKU3P, uncompressed, no IPROG) |
| `0x01001050` | Bitstream 1 (same header). WBSTAR = 0 and no IPROG anywhere, so it is never loaded automatically. |

This matches the [cnblogs write-up](https://www.cnblogs.com/foxcharon/p/23519658). Produced by
`scripts/analyze_flash.py` on our backup.

## Why a host can fail POST with the factory image

A PCIe endpoint must be configured and link-training soon after the slot powers up (about 100 ms after
PERST# deasserts, per the PCIe CEM spec). The factory image is a large uncompressed bitstream. Community
reports also show its PCIe core training at x4 or not at all, and dropping the link on warm reboot
([Chester Gillon](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c)). Some BIOSes halt
on a device that detects receivers but never trains.

The BSP's POST-safe image is the blinky example. It has no PCIe core, so the GT receivers are not
terminated and the host sees an empty slot. It is compressed and boots at a 72.9 MHz configuration clock.
The [PCIe DMA example](../examples/pcie_dma) can also be written to flash. Its 6.6 MB image loads in about
180 ms, longer than the 100 ms the PCIe spec allows, so keep the blinky image in flash unless your host is
known to wait (or you warm-reboot after power-up).
