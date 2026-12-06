<!-- SPDX-License-Identifier: MIT -->
# Flashing the AS02MC04

The FPGA boots from a **Micron MT25QU256** QSPI flash (32 MiB, 1.8 V) in Master SPI mode
(mode pins `M[2:0] = 001`, read with `make device-info`). JTAG always works regardless of the flash contents,
so a bad flash image can never brick the board: load a bitstream over JTAG and reprogram the flash.

All commands use Vivado 2025.1 over JTAG. The flash is programmed indirectly: Vivado first loads a small
"JTAG to SPI" bitstream into the FPGA, so the running design is replaced during every flash operation.

## 1. Back up the factory image first

The factory image is Alibaba's. It cannot be downloaded anywhere, so keep your own copy.
**Do not trust a single readback.** On our bench, individual JTAG readbacks returned short corrupted bursts
(see [troubleshooting](troubleshooting.md#flash-readback-differs-between-reads)). Read three times and
majority-vote:

```bash
for n in 1 2 3; do make flash-backup FLASH_BACKUP=~/as02mc04_flash_$n.bin; done   # ~2 min each at 15 MHz TCK
python3 scripts/flash_vote.py ~/as02mc04_factory.bin ~/as02mc04_flash_{1,2,3}.bin
python3 scripts/analyze_flash.py ~/as02mc04_factory.bin   # lists the bitstreams inside
```

`flash_vote.py` refuses to write anything if any byte lacks a majority. Take more readbacks in that case.
Our voted factory backup has sha256 `2c5bd713…92f28c10`. A different hash on your card is normal if your
factory image differs.

Do not publish the backup. It is the vendor's bitstream.

## 2. Build and write a flash image

```bash
make -C examples/blinky flash-image                       # -> examples/blinky/build/as02mc04_blinky.mcs
make -C examples/blinky flash FLASH_BACKUP=~/as02mc04_factory.bin
make flash-boot                                           # reconfigure from flash, check DONE / USR_ACCESS
```

Tested on our board: erase + program + verify of the 4.4 MB blinky image took 116 s, and the image then booted
from flash with the matching `USR_ACCESS` ([evidence](evidence/m3_flash.log)).
`flash` erases only the sectors the image covers, programs and verifies. Factory image 1 at `0x01001050` is
left in place. It refuses to run unless
`FLASH_BACKUP` points at a full 32 MiB backup. `flash-boot` issues a JTAG `JPROGRAM`, which has the same
effect as a power cycle for the FPGA, so you can test the new image without touching the PC. The
`USR_ACCESS` value it prints is the build timestamp of the image that booted.

To use your own design, include `board/xdc/config.xdc` (SPIx4, 4-byte addressing, compression, 72.9 MHz
configuration clock) and package it with
`vivado -mode batch -source scripts/make_flash_image.tcl -tclargs <design.bit> <design.mcs>`.

## 3. Restore the factory image

```bash
JTAG_FREQ=15000000 vivado -mode batch -source scripts/flash.tcl -tclargs restore ~/as02mc04_factory.bin ~/as02mc04_factory.bin
```

This erases the whole device (several minutes), then writes and verifies the backup. *Not yet exercised on our board.*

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

The BSP's **POST-safe image** is the blinky example. It has no PCIe core, so the GT receivers are not
terminated and the host sees an empty slot. It is compressed and boots at a 72.9 MHz configuration clock.
The [PCIe DMA example](../examples/pcie_dma) can also be written to flash. Its 6.6 MB image loads in about
180 ms, longer than the 100 ms the PCIe spec allows, so keep the blinky image in flash unless your host is
known to wait (or you warm-reboot after power-up).
