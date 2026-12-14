// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Backend-independent part of as02dma: register access, SYSMON, and the XDMA scatter-gather engines.
// Each transfer goes through the library's bounce buffer: one descriptor when the buffer is contiguous on
// the bus (IOMMU), one per 4 KiB page otherwise (no-IOMMU).

#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "internal.h"

#define AS02_EDMA_ERROR   1000   /* engine reported an error */
#define AS02_EDMA_COUNT   1001   /* engine completed fewer descriptors than queued */

enum dma_dir { DMA_TO_CARD, DMA_FROM_CARD };

as02_dev *as02_alloc(const struct as02_ops *ops, void *backend)
{
    as02_dev *dev = calloc(1, sizeof(*dev));
    if (dev) {
        dev->ops = ops;
        dev->backend = backend;
        dev->poll_timeout_us = 1000000;
    }
    return dev;
}

void as02_close(as02_dev *dev)
{
    if (!dev) {
        return;
    }
    if (dev->ops && dev->ops->close) {
        dev->ops->close(dev);
    }
    free(dev->page_iova);
    free(dev);
}

const char *as02_name(const as02_dev *dev)
{
    return dev->name;
}

size_t as02_dma_max(const as02_dev *dev)
{
    (void)dev;
    return AS02_DATA_BYTES;
}

uint64_t as02_iova(const as02_dev *dev, const void *p)
{
    size_t off = (size_t)((const uint8_t *)p - dev->dma_mem);
    if (dev->page_iova) {
        return dev->page_iova[off / AS02_PAGE_SIZE] + off % AS02_PAGE_SIZE;
    }
    return dev->iova_base + off;
}

int as02_read32(as02_dev *dev, uint32_t addr, uint32_t *value)
{
    if (addr % 4 || dev->user_bar_bytes < 4 || addr > dev->user_bar_bytes - 4) {
        return -EINVAL;
    }
    *value = dev->ops->user_read(dev, addr);
    return 0;
}

int as02_read_engine32(as02_dev *dev, uint32_t addr, uint32_t *value)
{
    if (addr % 4 || dev->dma_bar_bytes < 4 || addr > dev->dma_bar_bytes - 4) {
        return -EINVAL;
    }
    if (addr < XDMA_IRQ_BLOCK && (addr & 0xFFu) == XDMA_CH_STATUS_RC) {
        return -EPERM;
    }
    *value = dev->ops->dma_read(dev, addr);
    return 0;
}

int as02_write32(as02_dev *dev, uint32_t addr, uint32_t value)
{
    if (addr % 4 || dev->user_bar_bytes < 4 || addr > dev->user_bar_bytes - 4) {
        return -EINVAL;
    }
    dev->ops->user_write(dev, addr, value);
    return 0;
}

int as02_check_identity(as02_dev *dev)
{
    uint32_t id, example;
    int rc = as02_read32(dev, AS02_REG_ID, &id);
    if (!rc) {
        rc = as02_read32(dev, AS02_REG_EXAMPLE, &example);
    }
    if (rc) {
        return rc;
    }
    return (id == AS02_ID && example == AS02_EXAMPLE_PDMA) ? 0 : -ENODEV;
}

int as02_read_sysmon(as02_dev *dev, struct as02_sysmon *out)
{
    // SYSMONE4 status registers and transfer functions (AMD UG580).
    static const uint32_t reg[4] = {0x00, 0x01, 0x02, 0x06};   // temperature, VCCINT, VCCAUX, VCCBRAM
    uint32_t code[4];
    for (int i = 0; i < 4; i++) {
        int rc = as02_read32(dev, AS02_SYSMON_BASE + 4 * reg[i], &code[i]);
        if (rc) {
            return rc;
        }
        code[i] &= 0xFFFF;
    }
    out->temperature_c = code[0] * 509.3140064 / 65536.0 - 280.23087870;
    out->vccint_v = code[1] * 3.0 / 65536.0;
    out->vccaux_v = code[2] * 3.0 / 65536.0;
    out->vccbram_v = code[3] * 3.0 / 65536.0;
    return 0;
}

const char *as02_strerror(int err)
{
    switch (-err) {
    case AS02_EDMA_ERROR:
        return "DMA engine reported an error";
    case AS02_EDMA_COUNT:
        return "DMA engine stopped before the last descriptor";
    case ENODEV:
        return "no AS02MC04 running the pcie_dma example";
    default:
        return strerror(-err);
    }
}

static uint64_t now_us(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000u + (uint64_t)ts.tv_nsec / 1000u;
}

static void set_addr(uint32_t *lo, uint32_t *hi, uint64_t addr)
{
    *lo = (uint32_t)addr;
    *hi = (uint32_t)(addr >> 32);
}

// Fill the descriptor list for len bytes at the start of the data buffer; returns the descriptor count.
static unsigned build_descriptors(as02_dev *dev, enum dma_dir dir, uint64_t card_addr, size_t len)
{
    struct xdma_desc *desc = (struct xdma_desc *)(dev->dma_mem + AS02_DATA_BYTES);
    size_t done = 0;
    unsigned n = 0;
    while (done < len) {
        size_t chunk = len - done;
        if (dev->page_iova) {
            size_t room = AS02_PAGE_SIZE - done % AS02_PAGE_SIZE;
            chunk = chunk < room ? chunk : room;
        }
        uint64_t host = as02_iova(dev, dev->dma_mem + done);
        struct xdma_desc *d = &desc[n];
        memset(d, 0, sizeof(*d));
        d->control = XDMA_DESC_MAGIC;
        d->length = (uint32_t)chunk;
        if (dir == DMA_TO_CARD) {
            set_addr(&d->src_lo, &d->src_hi, host);
            set_addr(&d->dst_lo, &d->dst_hi, card_addr + done);
        } else {
            set_addr(&d->src_lo, &d->src_hi, card_addr + done);
            set_addr(&d->dst_lo, &d->dst_hi, host);
        }
        if (n > 0) {
            set_addr(&desc[n - 1].next_lo, &desc[n - 1].next_hi, as02_iova(dev, d));
        }
        done += chunk;
        n++;
    }
    desc[n - 1].control |= XDMA_DESC_STOP | XDMA_DESC_COMPLETED;
    return n;
}

// Clear RUN and wait for the channel to go idle, so no transfer can still land in the DMA memory.
// Returns false, and refuses all further DMA on this handle, if the engine will not stop.
static bool stop_engine(as02_dev *dev, uint32_t ch)
{
    dev->ops->dma_write(dev, ch + XDMA_CH_CONTROL, 0);
    const uint64_t deadline = now_us() + dev->poll_timeout_us;
    while (dev->ops->dma_read(dev, ch + XDMA_CH_STATUS) & XDMA_STAT_BUSY) {
        if (now_us() > deadline) {
            dev->engine_stuck = true;
            return false;
        }
    }
    (void)dev->ops->dma_read(dev, ch + XDMA_CH_STATUS_RC);
    // Whatever the engine wrote is visible before the caller reads the buffer.
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    return true;
}

static int run_engine(as02_dev *dev, enum dma_dir dir, unsigned count)
{
    const uint32_t ch = dir == DMA_TO_CARD ? XDMA_H2C_CHANNEL : XDMA_C2H_CHANNEL;
    const uint32_t sg = dir == DMA_TO_CARD ? XDMA_H2C_SGDMA : XDMA_C2H_SGDMA;
    const uint64_t first = as02_iova(dev, dev->dma_mem + AS02_DATA_BYTES);

    dev->ops->dma_write(dev, ch + XDMA_CH_CONTROL, 0);
    (void)dev->ops->dma_read(dev, ch + XDMA_CH_STATUS_RC);
    dev->ops->dma_write(dev, sg + XDMA_SG_DESC_LO, (uint32_t)first);
    dev->ops->dma_write(dev, sg + XDMA_SG_DESC_HI, (uint32_t)(first >> 32));
    dev->ops->dma_write(dev, sg + XDMA_SG_DESC_ADJ, 0);

    // The descriptors must be in memory before the engine starts fetching them.
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    dev->ops->dma_write(dev, ch + XDMA_CH_CONTROL,
                        XDMA_CTRL_RUN | XDMA_CTRL_IE_DESC_STOPPED | XDMA_CTRL_IE_DESC_COMPLETE | XDMA_CTRL_IE_ERRORS);

    // The last descriptor has STOP set, so a finished list always raises descriptor-stopped. Not-busy
    // alone is no proof: the first poll can see the engine before it has started.
    const uint64_t deadline = now_us() + dev->poll_timeout_us;
    uint32_t status;
    for (;;) {
        status = dev->ops->dma_read(dev, ch + XDMA_CH_STATUS);
        if (status & (XDMA_STAT_DESC_STOPPED | XDMA_STAT_ERRORS)) {
            break;
        }
        if (now_us() > deadline) {
            return stop_engine(dev, ch) ? -ETIMEDOUT : -EIO;
        }
    }
    const uint32_t completed = dev->ops->dma_read(dev, ch + XDMA_CH_COMPLETED);
    if (!stop_engine(dev, ch)) {
        return -EIO;
    }

    if (status & XDMA_STAT_ERRORS) {
        return -AS02_EDMA_ERROR;
    }
    return completed == count ? 0 : -AS02_EDMA_COUNT;
}

static int check_transfer(const as02_dev *dev, uint64_t card_addr, size_t len)
{
    if (dev->engine_stuck) {
        return -EIO;
    }
    return (len == 0 || card_addr >= AS02_MEMORY_BYTES || len > AS02_MEMORY_BYTES - card_addr) ? -EINVAL : 0;
}

long as02_dma_write(as02_dev *dev, uint64_t card_addr, const void *buf, size_t len)
{
    int rc = check_transfer(dev, card_addr, len);
    for (size_t done = 0; !rc && done < len;) {
        size_t chunk = len - done < AS02_DATA_BYTES ? len - done : AS02_DATA_BYTES;
        memcpy(dev->dma_mem, (const uint8_t *)buf + done, chunk);
        rc = run_engine(dev, DMA_TO_CARD, build_descriptors(dev, DMA_TO_CARD, card_addr + done, chunk));
        done += chunk;
    }
    return rc ? rc : (long)len;
}

long as02_dma_read(as02_dev *dev, uint64_t card_addr, void *buf, size_t len)
{
    int rc = check_transfer(dev, card_addr, len);
    for (size_t done = 0; !rc && done < len;) {
        size_t chunk = len - done < AS02_DATA_BYTES ? len - done : AS02_DATA_BYTES;
        rc = run_engine(dev, DMA_FROM_CARD, build_descriptors(dev, DMA_FROM_CARD, card_addr + done, chunk));
        if (!rc) {
            memcpy((uint8_t *)buf + done, dev->dma_mem, chunk);
        }
        done += chunk;
    }
    return rc ? rc : (long)len;
}
