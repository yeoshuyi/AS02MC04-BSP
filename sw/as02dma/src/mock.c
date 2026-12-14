// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// In-memory model of the pcie_dma card: pcie_dma_regs, SYSMON readings, and XDMA H2C/C2H channels that
// walk real descriptor lists in the library's DMA memory and move data to and from 512 KiB of card memory.
// It checks what the hardware checks (descriptor magic, card address range) so tests catch the same
// mistakes, and it can scatter the bus addresses page by page to exercise the no-IOMMU path.

#define _DEFAULT_SOURCE

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "internal.h"

#define MOCK_USER_BAR_BYTES  (64u * 1024u)
#define MOCK_DMA_BAR_BYTES   (64u * 1024u)
#define MOCK_IOVA_BASE       0x0000000180000000ull

#define XDMA_STAT_MAGIC_STOPPED (1u << 4)
#define XDMA_STAT_DESC_ERROR    (1u << 19)

struct mock {
    uint32_t scratch;
    uint32_t led;
    uint32_t cycles;
    uint32_t dma[MOCK_DMA_BAR_BYTES / 4];
    uint8_t card[AS02_MEMORY_BYTES];
    enum mock_fault fault;
    unsigned idle_polls[2];   /* MOCK_LATE_START: status reads left before channel n starts */
    uint32_t eth_scratch;
    uint32_t eth_ctrl;
    uint32_t eth_frame_len;
    uint32_t eth_tx[2];
    uint32_t eth_rx_ok[2];
};

#define MOCK_ETH_BASE        0x2000u
#define MOCK_ETH_END         0x3000u
#define MOCK_ETH_CTRL_MASK   0x8000F773u
#define MOCK_ETH_FRAMES_STEP 1000u    /* frames a running generator sends between two register reads */

static unsigned eth_loopback(const struct mock *m, unsigned port)
{
    return m->eth_ctrl >> (4 + 4 * port) & 7;
}

// There is no peer: a port only sees its own frames, in near-end loopback with matching polarity.
static int eth_loops_back(const struct mock *m, unsigned port)
{
    return eth_loopback(m, port) == 2 && (m->eth_ctrl >> (12 + port) & 1) == (m->eth_ctrl >> (14 + port) & 1);
}

static uint32_t mock_eth_read(struct mock *m, uint32_t addr)
{
    for (unsigned port = 0; port < 2; port++) {
        if (m->eth_ctrl >> port & 1) {
            m->eth_tx[port] += MOCK_ETH_FRAMES_STEP;
            if (eth_loops_back(m, port)) {
                m->eth_rx_ok[port] += MOCK_ETH_FRAMES_STEP;
            }
        }
    }
    const uint32_t reg = addr & 0xFC;   // the block decodes address bits 7:2 only
    switch (reg) {
    case 0x00: return AS02_ID;
    case 0x04: return 0x00010000;   // eth_sfp_regs keeps its own version
    case 0x08: return 0x45313047;       // "E10G"
    case 0x0C: return m->eth_scratch;
    case 0x10: return m->eth_ctrl;
    case 0x14: return m->eth_frame_len;
    case 0x18: {
        // QPLL locked, resets done, power good; SFP0 has a module, SFP1 does not (absent, no signal).
        uint32_t lock = (eth_loopback(m, 0) == 2) | (eth_loopback(m, 1) == 2) << 1;
        return 0x7 | lock << 4 | 0x300 | 1u << 13 | 1u << 15;
    }
    default:
        if (reg >= 0x20 && reg < 0x40) {
            const unsigned port = (reg - 0x20) >> 4;
            switch (reg & 0xC) {
            case 0x0: return m->eth_tx[port];
            case 0x4: return m->eth_rx_ok[port];
            }
        }
        return 0;
    }
}

static void mock_eth_write(struct mock *m, uint32_t addr, uint32_t value)
{
    switch (addr & 0xFC) {
    case 0x0C: m->eth_scratch = value; break;
    case 0x10: m->eth_ctrl = value & MOCK_ETH_CTRL_MASK; break;
    case 0x14: m->eth_frame_len = value & 0x3FFF; break;
    }
}

static uint32_t mock_user_read(as02_dev *dev, uint32_t addr)
{
    struct mock *m = dev->backend;
    if (addr >= MOCK_ETH_BASE && addr < MOCK_ETH_END) {
        return mock_eth_read(m, addr);
    }
    switch (addr) {
    case AS02_REG_ID:      return AS02_ID;
    case AS02_REG_VERSION: return 0x00010001;
    case AS02_REG_EXAMPLE: return AS02_EXAMPLE_PDMA;
    case AS02_REG_SCRATCH: return m->scratch;
    case AS02_REG_LED:     return m->led;
    case AS02_REG_STATUS:  return 0x1;                       // link up, MSI off
    case AS02_REG_CYCLES:  return m->cycles += 250;           // 1 us per read at 250 MHz
    // SYSMON codes for 40.0 C, VCCINT 0.850 V, VCCAUX 1.800 V, VCCBRAM 0.850 V.
    case AS02_SYSMON_BASE + 4 * 0x00: return 41206;
    case AS02_SYSMON_BASE + 4 * 0x01: return 18568;
    case AS02_SYSMON_BASE + 4 * 0x02: return 39322;
    case AS02_SYSMON_BASE + 4 * 0x06: return 18568;
    // Peak and minimum registers, codes recorded from a real card.
    case AS02_SYSMON_BASE + 4 * 0x20: return 0x9D58;
    case AS02_SYSMON_BASE + 4 * 0x21: return 0x49B2;
    case AS02_SYSMON_BASE + 4 * 0x22: return 0x9AEF;
    case AS02_SYSMON_BASE + 4 * 0x23: return 0x49B7;
    case AS02_SYSMON_BASE + 4 * 0x24: return 0x9A06;
    case AS02_SYSMON_BASE + 4 * 0x25: return 0x4806;
    case AS02_SYSMON_BASE + 4 * 0x26: return 0x99B1;
    case AS02_SYSMON_BASE + 4 * 0x27: return 0x4810;
    default:
        // Other register and SYSMON addresses read as zero; beyond them the demux answers DECERR.
        return addr < MOCK_ETH_BASE ? 0 : 0xFFFFFFFF;
    }
}

static void mock_user_write(as02_dev *dev, uint32_t addr, uint32_t value)
{
    struct mock *m = dev->backend;
    if (addr >= MOCK_ETH_BASE && addr < MOCK_ETH_END) {
        mock_eth_write(m, addr, value);
    } else if (addr == AS02_REG_SCRATCH) {
        m->scratch = value;
    } else if (addr == AS02_REG_LED) {
        m->led = value & 0xF;
    }
}

// Host pointer for a bus address range inside the DMA memory, or NULL (the IOMMU would fault).
static uint8_t *host_ptr(as02_dev *dev, uint64_t iova, size_t len)
{
    if (!dev->page_iova) {
        if (iova < dev->iova_base || iova + len > dev->iova_base + AS02_DMA_BYTES) {
            return NULL;
        }
        return dev->dma_mem + (iova - dev->iova_base);
    }
    for (size_t page = 0; page < AS02_DMA_BYTES / AS02_PAGE_SIZE; page++) {
        uint64_t start = dev->page_iova[page];
        if (iova >= start && iova + len <= start + AS02_PAGE_SIZE) {
            return dev->dma_mem + page * AS02_PAGE_SIZE + (iova - start);
        }
    }
    return NULL;
}

static uint64_t join(uint32_t lo, uint32_t hi)
{
    return (uint64_t)hi << 32 | lo;
}

static void run_channel(as02_dev *dev, uint32_t ch, uint32_t sg, int to_card)
{
    struct mock *m = dev->backend;
    uint64_t next = join(m->dma[(sg + XDMA_SG_DESC_LO) / 4], m->dma[(sg + XDMA_SG_DESC_HI) / 4]);
    uint32_t status = XDMA_STAT_DESC_STOPPED;
    uint32_t completed = 0;

    for (;;) {
        struct xdma_desc *d = (struct xdma_desc *)host_ptr(dev, next, sizeof(*d));
        if (!d || (d->control & 0xFFFF0000u) != XDMA_DESC_MAGIC) {
            status |= XDMA_STAT_MAGIC_STOPPED;
            break;
        }
        uint64_t card = join(to_card ? d->dst_lo : d->src_lo, to_card ? d->dst_hi : d->src_hi);
        uint64_t host = join(to_card ? d->src_lo : d->dst_lo, to_card ? d->src_hi : d->dst_hi);
        uint8_t *p = host_ptr(dev, host, d->length);
        if (!p || card >= AS02_MEMORY_BYTES || d->length > AS02_MEMORY_BYTES - card) {
            status |= XDMA_STAT_DESC_ERROR;
            break;
        }
        if (to_card) {
            memcpy(m->card + card, p, d->length);
        } else {
            memcpy(p, m->card + card, d->length);
        }
        completed++;
        if (d->control & XDMA_DESC_STOP) {
            status |= XDMA_STAT_DESC_COMPLETED;
            break;
        }
        next = join(d->next_lo, d->next_hi);
    }
    m->dma[(ch + XDMA_CH_STATUS) / 4] = status;
    m->dma[(ch + XDMA_CH_STATUS_RC) / 4] = status;
    m->dma[(ch + XDMA_CH_COMPLETED) / 4] = completed;
}

static uint32_t mock_dma_read(as02_dev *dev, uint32_t addr)
{
    struct mock *m = dev->backend;
    for (int c = 0; c < 2; c++) {
        const uint32_t ch = c ? XDMA_C2H_CHANNEL : XDMA_H2C_CHANNEL;
        if (addr == ch + XDMA_CH_STATUS && m->idle_polls[c] && --m->idle_polls[c] == 0) {
            run_channel(dev, ch, c ? XDMA_C2H_SGDMA : XDMA_H2C_SGDMA, !c);
        }
    }
    uint32_t value = m->dma[addr / 4];
    if ((addr & 0xFFFu) == XDMA_CH_STATUS_RC && addr < 0x2000) {
        m->dma[addr / 4] = 0;
        m->dma[(addr - XDMA_CH_STATUS_RC + XDMA_CH_STATUS) / 4] = 0;
    }
    return value;
}

static void mock_dma_write(as02_dev *dev, uint32_t addr, uint32_t value)
{
    struct mock *m = dev->backend;
    const uint32_t before = m->dma[addr / 4];
    m->dma[addr / 4] = value;
    const int channel_control = addr == XDMA_H2C_CHANNEL + XDMA_CH_CONTROL || addr == XDMA_C2H_CHANNEL + XDMA_CH_CONTROL;
    if (channel_control && m->fault == MOCK_LATE_START) {
        if (value & ~before & XDMA_CTRL_RUN) {
            m->idle_polls[addr == XDMA_C2H_CHANNEL + XDMA_CH_CONTROL] = 3;
        }
        return;
    }
    if (channel_control && m->fault != MOCK_OK) {
        // A hung engine is busy while running; clearing RUN stops it unless it ignores that too.
        const int busy = (value & XDMA_CTRL_RUN) || m->fault == MOCK_HANG_UNSTOPPABLE;
        m->dma[(addr - XDMA_CH_CONTROL + XDMA_CH_STATUS) / 4] = busy ? XDMA_STAT_BUSY : 0;
        return;
    }
    if (addr == XDMA_H2C_CHANNEL + XDMA_CH_CONTROL && (value & ~before & XDMA_CTRL_RUN)) {
        run_channel(dev, XDMA_H2C_CHANNEL, XDMA_H2C_SGDMA, 1);
    } else if (addr == XDMA_C2H_CHANNEL + XDMA_CH_CONTROL && (value & ~before & XDMA_CTRL_RUN)) {
        run_channel(dev, XDMA_C2H_CHANNEL, XDMA_C2H_SGDMA, 0);
    }
}

static void mock_close(as02_dev *dev)
{
    free(dev->dma_mem);
    free(dev->backend);
}

static const struct as02_ops mock_ops = {
    .user_read = mock_user_read,
    .user_write = mock_user_write,
    .dma_read = mock_dma_read,
    .dma_write = mock_dma_write,
    .close = mock_close,
};

static int open_mock(as02_dev **out, int paged)
{
    struct mock *m = calloc(1, sizeof(*m));
    as02_dev *dev = m ? as02_alloc(&mock_ops, m) : NULL;
    uint8_t *mem = dev ? aligned_alloc(AS02_PAGE_SIZE, AS02_DMA_BYTES) : NULL;
    if (!mem) {
        free(dev);
        free(m);
        return -ENOMEM;
    }
    memset(mem, 0, AS02_DMA_BYTES);
    m->eth_frame_len = 1514;
    dev->dma_mem = mem;
    dev->dma_map_bytes = AS02_DMA_BYTES;
    dev->user_bar_bytes = MOCK_USER_BAR_BYTES;
    dev->dma_bar_bytes = MOCK_DMA_BAR_BYTES;
    dev->iova_base = MOCK_IOVA_BASE;
    // Identifier and config registers as read from a real card (pcie_dma, XDMA 4.2).
    for (uint32_t block = 0; block <= 6; block++) {
        m->dma[block * 0x1000u / 4] = XDMA_ID_VALUE | block << 16 | 0x06u;
    }
    m->dma[(XDMA_CONFIG_BLOCK + 0x08) / 4] = 1;        // max payload 256 B
    m->dma[(XDMA_CONFIG_BLOCK + 0x0C) / 4] = 2;        // max read request 512 B
    m->dma[(XDMA_CONFIG_BLOCK + 0x10) / 4] = 0x1234;   // system ID
    m->dma[(XDMA_CONFIG_BLOCK + 0x18) / 4] = 2;        // 256-bit data path
    if (paged) {
        // Pages in reverse bus order, so any transfer that assumes contiguity lands in the wrong place.
        const size_t pages = AS02_DMA_BYTES / AS02_PAGE_SIZE;
        dev->page_iova = calloc(pages, sizeof(*dev->page_iova));
        if (!dev->page_iova) {
            as02_close(dev);
            return -ENOMEM;
        }
        for (size_t i = 0; i < pages; i++) {
            dev->page_iova[i] = MOCK_IOVA_BASE + (pages - 1 - i) * AS02_PAGE_SIZE;
        }
    }
    snprintf(dev->name, sizeof(dev->name), "mock%s", paged ? " (no-IOMMU)" : "");
    *out = dev;
    return 0;
}

void as02_mock_fault(as02_dev *dev, enum mock_fault fault)
{
    struct mock *m = dev->backend;
    m->fault = fault;
    m->idle_polls[0] = m->idle_polls[1] = 0;
    if (fault == MOCK_OK) {
        m->dma[(XDMA_H2C_CHANNEL + XDMA_CH_STATUS) / 4] = 0;
        m->dma[(XDMA_C2H_CHANNEL + XDMA_CH_STATUS) / 4] = 0;
    }
}

int as02_open_mock(as02_dev **dev)
{
    return open_mock(dev, 0);
}

int as02_open_mock_paged(as02_dev **dev)
{
    return open_mock(dev, 1);
}
