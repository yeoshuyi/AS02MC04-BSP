/* SPDX-License-Identifier: MIT */
/* Copyright (c) 2026 AS02MC04-BSP contributors */
/* Shared between the core (XDMA engine logic) and the backends (VFIO, mock). */
#ifndef AS02DMA_INTERNAL_H
#define AS02DMA_INTERNAL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "as02dma.h"

#define AS02_PAGE_SIZE     4096u
#define AS02_DATA_BYTES    (1024u * 1024u)                        /* DMA bounce buffer */
#define AS02_DESC_BYTES    (2u * AS02_PAGE_SIZE)                  /* room for one descriptor per page */
#define AS02_DMA_BYTES     (AS02_DATA_BYTES + AS02_DESC_BYTES)

/* XDMA register map (AMD PG195), offsets in the DMA BAR. */
#define XDMA_H2C_CHANNEL   0x0000u
#define XDMA_C2H_CHANNEL   0x1000u
#define XDMA_IRQ_BLOCK     0x2000u
#define XDMA_CONFIG_BLOCK  0x3000u
#define XDMA_H2C_SGDMA     0x4000u
#define XDMA_C2H_SGDMA     0x5000u

#define XDMA_CH_IDENTIFIER 0x00u
#define XDMA_CH_CONTROL    0x04u
#define XDMA_CH_STATUS     0x40u
#define XDMA_CH_STATUS_RC  0x44u   /* read clears */
#define XDMA_CH_COMPLETED  0x48u

#define XDMA_SG_DESC_LO    0x80u
#define XDMA_SG_DESC_HI    0x84u
#define XDMA_SG_DESC_ADJ   0x88u

#define XDMA_ID_MASK       0xFFF00000u
#define XDMA_ID_VALUE      0x1FC00000u   /* bits 31:20 of every XDMA register block identifier */
#define XDMA_ID_TARGET(v)  (((v) >> 16) & 0xFu)   /* 0 = H2C channel, 1 = C2H channel */

#define XDMA_CTRL_RUN              (1u << 0)
#define XDMA_CTRL_IE_DESC_STOPPED  (1u << 1)
#define XDMA_CTRL_IE_DESC_COMPLETE (1u << 2)
#define XDMA_CTRL_IE_ERRORS        0x00FFFE38u   /* alignment, magic, length, read, write, descriptor */

#define XDMA_STAT_BUSY             (1u << 0)
#define XDMA_STAT_DESC_STOPPED     (1u << 1)
#define XDMA_STAT_DESC_COMPLETED   (1u << 2)
#define XDMA_STAT_ERRORS           0x00FFFE38u

#define XDMA_DESC_MAGIC            0xAD4B0000u
#define XDMA_DESC_STOP             (1u << 0)
#define XDMA_DESC_COMPLETED        (1u << 1)
#define XDMA_DESC_MAX_LEN          0x0FFFFFFFu

/* One XDMA descriptor, 32 bytes, little endian. */
struct xdma_desc {
    uint32_t control;
    uint32_t length;
    uint32_t src_lo;
    uint32_t src_hi;
    uint32_t dst_lo;
    uint32_t dst_hi;
    uint32_t next_lo;
    uint32_t next_hi;
};

struct as02_ops {
    uint32_t (*user_read)(as02_dev *dev, uint32_t addr);
    void (*user_write)(as02_dev *dev, uint32_t addr, uint32_t value);
    uint32_t (*dma_read)(as02_dev *dev, uint32_t addr);
    void (*dma_write)(as02_dev *dev, uint32_t addr, uint32_t value);
    void (*close)(as02_dev *dev);
};

struct as02_dev {
    const struct as02_ops *ops;
    void *backend;
    char name[64];

    /* Host memory the engines can reach: data buffer, then descriptors. */
    uint8_t *dma_mem;
    uint64_t iova_base;      /* bus address of dma_mem when it is contiguous on the bus */
    uint64_t *page_iova;     /* per-page bus addresses when it is not (no-IOMMU), else NULL */

    size_t dma_map_bytes;    /* length of the dma_mem mapping (AS02_DMA_BYTES, or a whole hugepage) */

    uint32_t user_bar_bytes;
    uint32_t dma_bar_bytes;
    unsigned poll_timeout_us;
    bool engine_stuck;       /* an engine ignored a stop; the DMA memory may still be written */
};

/* Bus address of a byte in dev->dma_mem. */
uint64_t as02_iova(const as02_dev *dev, const void *p);

/* Allocate and zero a device with the given backend; frees with as02_close. */
as02_dev *as02_alloc(const struct as02_ops *ops, void *backend);

/* Mock with scattered per-page bus addresses, as in VFIO no-IOMMU mode. For tests. */
int as02_open_mock_paged(as02_dev **dev);

/*
 * Make the mock's engines misbehave, for tests: they stay busy until stopped, or ignore the stop too,
 * or (MOCK_LATE_START) still read idle for the first few status polls after RUN before they start.
 */
enum mock_fault { MOCK_OK, MOCK_HANG, MOCK_HANG_UNSTOPPABLE, MOCK_LATE_START };
void as02_mock_fault(as02_dev *dev, enum mock_fault fault);

#endif
