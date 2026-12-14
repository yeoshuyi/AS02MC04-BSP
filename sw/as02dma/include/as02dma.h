/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 AS02MC04-BSP contributors */
/*
 * as02dma: userspace (kernel-bypass) driver for the AS02MC04 pcie_dma example.
 *
 * The card is bound to vfio-pci; this library maps its BARs and drives the XDMA scatter-gather engines
 * directly, with DMA buffers mapped through the IOMMU (or, in VFIO no-IOMMU mode, by physical address).
 * A mock backend emulates the card in memory for tests and for trying the tools without hardware.
 *
 * All functions return 0 (or a count) on success and a negative errno on failure.
 */
#ifndef AS02DMA_H
#define AS02DMA_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AS02_VENDOR_ID       0x10ee
#define AS02_DEVICE_ID       0x9038

/* pcie_dma_regs, at the start of the AXI4-Lite BAR. */
#define AS02_REG_ID          0x00   /* 0x41533032 "AS02" */
#define AS02_REG_VERSION     0x04
#define AS02_REG_EXAMPLE     0x08   /* 0x50444D41 "PDMA" */
#define AS02_REG_SCRATCH     0x0C
#define AS02_REG_LED         0x10   /* [3:0] user LEDs; LED 0 is also on while the link is up */
#define AS02_REG_STATUS      0x14   /* [0] link up, [1] MSI enabled */
#define AS02_REG_CYCLES      0x18   /* free-running 250 MHz counter */
#define AS02_SYSMON_BASE     0x1000 /* SYSMONE4 DRP register n at AS02_SYSMON_BASE + 4 * n */

#define AS02_ID              0x41533032u
#define AS02_EXAMPLE_PDMA    0x50444D41u
#define AS02_MEMORY_BYTES    (512u * 1024u)

typedef struct as02_dev as02_dev;

struct as02_sysmon {
    double temperature_c;
    double vccint_v;
    double vccaux_v;
    double vccbram_v;
};

/* Open a card bound to vfio-pci. bdf is "0000:01:00.0", or NULL for the first 10ee:9038 found. */
int as02_open_vfio(as02_dev **dev, const char *bdf);

/* Open an in-memory model of the card (registers, SYSMON and the DMA engines with 512 KiB). */
int as02_open_mock(as02_dev **dev);

void as02_close(as02_dev *dev);

/* Human-readable description of the open device (PCI address or "mock"). */
const char *as02_name(const as02_dev *dev);

/* 32-bit access to the AXI4-Lite BAR (pcie_dma_regs and SYSMON). addr must be 4-byte aligned. */
int as02_read32(as02_dev *dev, uint32_t addr, uint32_t *value);
int as02_write32(as02_dev *dev, uint32_t addr, uint32_t value);

/* Read a register of the DMA engine (the XDMA BAR, AMD PG195), for diagnostics. -EPERM for the channel
 * status registers that clear on read (channel offset 0x44), which would lose a transfer's status. */
int as02_read_engine32(as02_dev *dev, uint32_t addr, uint32_t *value);

int as02_read_sysmon(as02_dev *dev, struct as02_sysmon *out);

/* Checks the ID and EXAMPLE registers; returns -ENODEV if the card is not running pcie_dma. */
int as02_check_identity(as02_dev *dev);

/*
 * DMA between host memory and card memory (card AXI addresses 0 .. AS02_MEMORY_BYTES - 1).
 * Any alignment and length up to the size of the library's DMA buffer (as02_dma_max) is allowed;
 * longer transfers are split. Returns the number of bytes moved, or a negative error:
 * -ETIMEDOUT when the engine did not finish (it is stopped and idle again, so the next call can retry),
 * -EIO when the engine would not stop. The card may then still write the library's DMA memory, so every
 * later transfer on this handle fails with -EIO; close it and reset the card (e.g. reload the bitstream).
 */
long as02_dma_write(as02_dev *dev, uint64_t card_addr, const void *buf, size_t len);
long as02_dma_read(as02_dev *dev, uint64_t card_addr, void *buf, size_t len);
size_t as02_dma_max(const as02_dev *dev);

/* Message for a negative return value (strerror, plus the library's own codes). */
const char *as02_strerror(int err);

#ifdef __cplusplus
}
#endif

#endif
