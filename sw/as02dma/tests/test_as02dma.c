// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// Unit tests of the library against the mock card, with contiguous (IOMMU) and per-page (no-IOMMU) bus
// addresses. Exit 0 = PASS.

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "as02dma.h"
#include "internal.h"

static int failures;

#define CHECK(cond)                                                              \
    do {                                                                         \
        if (!(cond)) {                                                           \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);      \
            failures++;                                                          \
        }                                                                        \
    } while (0)

static void fill(uint8_t *p, size_t len, unsigned seed)
{
    for (size_t i = 0; i < len; i++) {
        seed = seed * 1103515245u + 12345u;
        p[i] = (uint8_t)(seed >> 16);
    }
}

static void test_registers(as02_dev *dev)
{
    uint32_t v;
    CHECK(as02_check_identity(dev) == 0);
    CHECK(as02_write32(dev, AS02_REG_SCRATCH, 0xA5A55A5A) == 0);
    CHECK(as02_read32(dev, AS02_REG_SCRATCH, &v) == 0 && v == 0xA5A55A5A);
    CHECK(as02_read32(dev, AS02_REG_STATUS, &v) == 0 && (v & 1));
    CHECK(as02_read32(dev, 2, &v) == -EINVAL);
    CHECK(as02_write32(dev, 0x10000, 0) == -EINVAL);
    CHECK(as02_read32(dev, 0xFFFFFFFCu, &v) == -EINVAL);    // addr + 4 wraps to 0 in 32 bits
    CHECK(as02_write32(dev, 0xFFFFFFFCu, 0) == -EINVAL);
    CHECK(as02_read32(dev, 0xFFFCu, &v) == 0);              // last word of the 64 KiB BAR

    struct as02_sysmon s;
    CHECK(as02_read_sysmon(dev, &s) == 0);
    CHECK(s.temperature_c > 39.9 && s.temperature_c < 40.1);
    CHECK(s.vccint_v > 0.84 && s.vccint_v < 0.86);
    CHECK(s.vccaux_v > 1.79 && s.vccaux_v < 1.81);
}

static void test_ethernet(as02_dev *dev)
{
    uint32_t v;
    CHECK(as02_read32(dev, 0x2008, &v) == 0 && v == 0x45313047);
    CHECK(as02_read32(dev, 0x2108, &v) == 0 && v == 0x45313047);        // only address bits 7:2 are decoded
    CHECK(as02_read32(dev, 0x2014, &v) == 0 && v == 1514);
    CHECK(as02_write32(dev, 0x2010, 0xFFFFFFFFu) == 0);
    CHECK(as02_read32(dev, 0x2010, &v) == 0 && v == 0x8000F773);
    CHECK(as02_write32(dev, 0x2010, 0) == 0);
    uint32_t tx0, ok0;
    CHECK(as02_read32(dev, 0x2020, &tx0) == 0 && as02_read32(dev, 0x2024, &ok0) == 0);
    CHECK(as02_write32(dev, 0x2010, 0x21) == 0);                        // port 0 generator, near-end loopback
    CHECK(as02_read32(dev, 0x2020, &v) == 0 && v - tx0 == 1000);
    CHECK(as02_read32(dev, 0x2024, &v) == 0 && v - ok0 == 2000);
    CHECK(as02_write32(dev, 0x2010, 0x21 | 1u << 12) == 0);             // TX inverted only: nothing comes back
    CHECK(as02_read32(dev, 0x2024, &v) == 0 && v - ok0 == 2000);
    CHECK(as02_read32(dev, 0x3000, &v) == 0 && v == 0xFFFFFFFF);
    CHECK(as02_write32(dev, 0x2010, 0) == 0);
}

static void round_trip(as02_dev *dev, uint64_t addr, size_t len, unsigned seed)
{
    uint8_t *out = malloc(len), *in = malloc(len);
    fill(out, len, seed);
    memset(in, 0, len);
    long w = as02_dma_write(dev, addr, out, len);
    long r = as02_dma_read(dev, addr, in, len);
    if (w != (long)len || r != (long)len || memcmp(out, in, len)) {
        fprintf(stderr, "FAIL round trip addr=0x%llx len=%zu: write %ld read %ld\n",
                (unsigned long long)addr, len, w, r);
        failures++;
    }
    free(out);
    free(in);
}

static void test_dma(as02_dev *dev)
{
    round_trip(dev, 0, AS02_MEMORY_BYTES, 1);
    round_trip(dev, 1, 31, 2);
    round_trip(dev, 4095, 2, 3);
    round_trip(dev, 4000, 3 * AS02_PAGE_SIZE + 17, 4);
    round_trip(dev, AS02_MEMORY_BYTES - 64, 64, 5);
    for (unsigned i = 0; i < 50; i++) {
        size_t len = 1 + (size_t)rand() % (64 * 1024);
        round_trip(dev, (uint64_t)rand() % (AS02_MEMORY_BYTES - len), len, 100 + i);
    }

    // A neighbouring transfer must not disturb data already on the card.
    uint8_t a[256], b[256], back[256];
    fill(a, sizeof(a), 7);
    fill(b, sizeof(b), 8);
    CHECK(as02_dma_write(dev, 0x1000, a, sizeof(a)) == sizeof(a));
    CHECK(as02_dma_write(dev, 0x1100, b, sizeof(b)) == sizeof(b));
    CHECK(as02_dma_read(dev, 0x1000, back, sizeof(back)) == sizeof(back) && !memcmp(a, back, sizeof(a)));

    // Out of range, empty, and past-the-end transfers are refused before touching the engine.
    CHECK(as02_dma_write(dev, AS02_MEMORY_BYTES, a, 1) == -EINVAL);
    CHECK(as02_dma_read(dev, AS02_MEMORY_BYTES - 1, back, 2) == -EINVAL);
    CHECK(as02_dma_read(dev, 0, back, 0) == -EINVAL);
}

// A transfer that never completes must leave the engine stopped and idle before the error returns.
static void test_timeout(as02_dev *dev)
{
    uint8_t buf[64] = {0};
    dev->poll_timeout_us = 1000;

    as02_mock_fault(dev, MOCK_HANG);
    CHECK(as02_dma_write(dev, 0, buf, sizeof(buf)) == -ETIMEDOUT);
    CHECK(!(dev->ops->dma_read(dev, XDMA_H2C_CHANNEL + XDMA_CH_STATUS) & XDMA_STAT_BUSY));
    CHECK(!(dev->ops->dma_read(dev, XDMA_H2C_CHANNEL + XDMA_CH_CONTROL) & XDMA_CTRL_RUN));
    as02_mock_fault(dev, MOCK_OK);
    round_trip(dev, 0, 4096, 9);                       // a stopped engine is reusable

    // An engine that ignores the stop may still write the buffer: refuse all further DMA.
    as02_mock_fault(dev, MOCK_HANG_UNSTOPPABLE);
    CHECK(as02_dma_read(dev, 0, buf, sizeof(buf)) == -EIO);
    as02_mock_fault(dev, MOCK_OK);
    CHECK(as02_dma_write(dev, 0, buf, sizeof(buf)) == -EIO);
    CHECK(as02_dma_read(dev, 0, buf, sizeof(buf)) == -EIO);
}

// The first status read after RUN can find the engine not yet busy; that is not a finished transfer.
static void test_late_start(as02_dev *dev)
{
    as02_mock_fault(dev, MOCK_LATE_START);
    round_trip(dev, 0x2000, 3 * AS02_PAGE_SIZE + 5, 11);
    as02_mock_fault(dev, MOCK_OK);
}

// Expected values are the registers of a real card (pcie_dma, XDMA 4.2) read over PCIe.
static void test_engine_registers(as02_dev *dev)
{
    uint32_t v = 0;
    CHECK(as02_read_engine32(dev, 0x0000, &v) == 0 && v == 0x1FC00006);   // H2C channel identifier
    CHECK(as02_read_engine32(dev, 0x1000, &v) == 0 && v == 0x1FC10006);   // C2H channel identifier
    CHECK(as02_read_engine32(dev, 0x3000, &v) == 0 && v == 0x1FC30006);   // config block identifier
    CHECK(as02_read_engine32(dev, 0x3008, &v) == 0 && v == 1);            // max payload 256 B
    CHECK(as02_read_engine32(dev, 0x300C, &v) == 0 && v == 2);            // max read request 512 B
    CHECK(as02_read_engine32(dev, 0x6000, &v) == 0 && v == 0x1FC60006);   // SGDMA common identifier
    CHECK(as02_read_engine32(dev, 2, &v) == -EINVAL);
    CHECK(as02_read_engine32(dev, 0x10000, &v) == -EINVAL);
    CHECK(as02_read_engine32(dev, 0xFFFFFFFC, &v) == -EINVAL);
    // The read-to-clear status registers would lose a running transfer's status: refused.
    CHECK(as02_read_engine32(dev, 0x0044, &v) == -EPERM);
    CHECK(as02_read_engine32(dev, 0x1044, &v) == -EPERM);
    CHECK(as02_read_engine32(dev, 0x0144, &v) == -EPERM);   // channel 1, if the core had one
    CHECK(as02_read_engine32(dev, 0x2044, &v) == 0);        // IRQ block: not a channel status register
    CHECK(as02_read_engine32(dev, 0xFFFC, &v) == 0);        // last word of the BAR
}

static void run(const char *what, int (*open_fn)(as02_dev **))
{
    as02_dev *dev = NULL;
    int rc = open_fn(&dev);
    CHECK(rc == 0);
    if (rc) {
        return;
    }
    int before = failures;
    test_registers(dev);
    test_ethernet(dev);
    test_engine_registers(dev);
    test_dma(dev);
    test_late_start(dev);
    test_timeout(dev);
    printf("%s: %s\n", failures == before ? "ok  " : "FAIL", what);
    as02_close(dev);
}

int main(void)
{
    srand(1);
    run("mock, contiguous bus addresses (IOMMU)", as02_open_mock);
    run("mock, per-page bus addresses (no-IOMMU)", as02_open_mock_paged);
    CHECK(strcmp(as02_strerror(-ENODEV), "no AS02MC04 running the pcie_dma example") == 0);
    printf("%s: as02dma unit tests\n", failures ? "FAIL" : "PASS");
    return failures ? 1 : 0;
}
