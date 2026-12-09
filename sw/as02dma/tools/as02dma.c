// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// as02dma: command-line tool for the AS02MC04 pcie_dma example over the kernel-bypass library.

#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "as02dma.h"

static const char usage[] =
    "usage: as02dma [--device <bdf> | --mock] <command> [args]\n"
    "\n"
    "  info                         identity, link, LEDs and SYSMON\n"
    "  read <addr>                  32-bit read from the AXI4-Lite BAR\n"
    "  write <addr> <value>         32-bit write to the AXI4-Lite BAR\n"
    "  led <0..15>                  set the four user LEDs\n"
    "  h2c <card addr> <file>       DMA a file into card memory\n"
    "  c2h <card addr> <len> <file> DMA card memory into a file ('-' for stdout)\n"
    "  bench [bytes]                DMA throughput (default 512 KiB) and 64-byte latency, both directions\n"
    "  test                         register, SYSMON and DMA self-test; prints PASS or FAIL\n"
    "\n"
    "The card must be bound to vfio-pci (see sw/as02dma/README.md). --mock uses an in-memory model.\n";

static int fail(const char *what, int rc)
{
    fprintf(stderr, "as02dma: %s: %s\n", what, as02_strerror(rc));
    return 1;
}

static int parse_u64(const char *s, unsigned long long *v)
{
    char *end;
    errno = 0;
    *v = strtoull(s, &end, 0);
    return (errno || *end || end == s) ? -EINVAL : 0;
}

// Register addresses and values are 32 bits wide; anything wider is refused rather than truncated.
static int parse_u32(const char *s, unsigned long long *v)
{
    return (parse_u64(s, v) || *v > UINT32_MAX) ? -EINVAL : 0;
}

static double seconds(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + ts.tv_nsec / 1e9;
}

static int cmd_info(as02_dev *dev)
{
    uint32_t id, version, example, status, led;
    struct as02_sysmon s;
    int rc = as02_read32(dev, AS02_REG_ID, &id);
    rc = rc ? rc : as02_read32(dev, AS02_REG_VERSION, &version);
    rc = rc ? rc : as02_read32(dev, AS02_REG_EXAMPLE, &example);
    rc = rc ? rc : as02_read32(dev, AS02_REG_STATUS, &status);
    rc = rc ? rc : as02_read32(dev, AS02_REG_LED, &led);
    rc = rc ? rc : as02_read_sysmon(dev, &s);
    if (rc) {
        return fail("info", rc);
    }
    printf("device       %s\n", as02_name(dev));
    printf("id           0x%08x %s\n", id, id == AS02_ID ? "(AS02)" : "(unexpected)");
    printf("example      0x%08x %s\n", example, example == AS02_EXAMPLE_PDMA ? "(pcie_dma)" : "(unexpected)");
    printf("version      %u.%u\n", version >> 16, version & 0xFFFF);
    printf("link         %s, MSI %s\n", status & 1 ? "up" : "down", status & 2 ? "on" : "off");
    printf("leds         0x%x\n", led & 0xF);
    printf("temperature  %.1f C\n", s.temperature_c);
    printf("vccint       %.3f V\n", s.vccint_v);
    printf("vccaux       %.3f V\n", s.vccaux_v);
    printf("vccbram      %.3f V\n", s.vccbram_v);
    return 0;
}

static int cmd_h2c(as02_dev *dev, unsigned long long addr, const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f) {
        return fail(path, -errno);
    }
    // One byte more than the card holds, so a file that does not fit is refused, not truncated.
    unsigned char *buf = malloc(AS02_MEMORY_BYTES + 1);
    size_t len = buf ? fread(buf, 1, AS02_MEMORY_BYTES + 1, f) : 0;
    long rc = !buf ? -ENOMEM : ferror(f) ? -EIO : len > AS02_MEMORY_BYTES ? -EFBIG
            : as02_dma_write(dev, addr, buf, len);
    fclose(f);
    free(buf);
    if (rc < 0) {
        return fail("h2c", (int)rc);
    }
    fprintf(stderr, "wrote %ld bytes at 0x%llx\n", rc, addr);
    return 0;
}

static int cmd_c2h(as02_dev *dev, unsigned long long addr, unsigned long long len, const char *path)
{
    unsigned char *buf = len <= AS02_MEMORY_BYTES ? malloc(len) : NULL;
    long rc = buf ? as02_dma_read(dev, addr, buf, len) : -EINVAL;
    if (rc < 0) {
        free(buf);
        return fail("c2h", (int)rc);
    }
    FILE *f = strcmp(path, "-") ? fopen(path, "wb") : stdout;
    int ok = f && fwrite(buf, 1, len, f) == len;
    if (f && f != stdout) {
        ok = !fclose(f) && ok;
    }
    free(buf);
    return ok ? 0 : fail(path, -EIO);
}

static int cmp_double(const void *a, const void *b)
{
    const double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

// Time single 64-byte transfers, each one a full submit, run and completion poll, so the figures are the
// per-transfer cost an application sees (descriptor setup, doorbell, PCIe round trips, bounce copy).
static int bench_latency(as02_dev *dev, int dir)
{
    enum { SAMPLES = 1000, BYTES = 64 };
    static double us[SAMPLES];
    unsigned char buf[BYTES] = {0};
    for (int i = 0; i < SAMPLES; i++) {
        double t0 = seconds();
        long rc = dir ? as02_dma_read(dev, 0, buf, BYTES) : as02_dma_write(dev, 0, buf, BYTES);
        us[i] = (seconds() - t0) * 1e6;
        if (rc < 0) {
            return (int)rc;
        }
    }
    qsort(us, SAMPLES, sizeof(us[0]), cmp_double);
    printf("%s  %d bytes x %d: latency min %.1f us, median %.1f us, p99 %.1f us, max %.1f us\n",
           dir ? "c2h" : "h2c", BYTES, SAMPLES, us[0], us[SAMPLES / 2], us[SAMPLES * 99 / 100], us[SAMPLES - 1]);
    return 0;
}

static int cmd_bench(as02_dev *dev, size_t len)
{
    unsigned char *buf = len && len <= AS02_MEMORY_BYTES ? malloc(len) : NULL;
    if (!buf) {
        return fail("bench", -EINVAL);
    }
    memset(buf, 0x5A, len);
    const int rounds = 64;
    for (int dir = 0; dir < 2; dir++) {
        double t0 = seconds();
        for (int i = 0; i < rounds; i++) {
            long rc = dir ? as02_dma_read(dev, 0, buf, len) : as02_dma_write(dev, 0, buf, len);
            if (rc < 0) {
                free(buf);
                return fail("bench", (int)rc);
            }
        }
        double dt = seconds() - t0;
        printf("%s  %zu bytes x %d: %.1f MB/s\n", dir ? "c2h" : "h2c", len, rounds, len * rounds / dt / 1e6);
    }
    free(buf);
    for (int dir = 0; dir < 2; dir++) {
        int rc = bench_latency(dev, dir);
        if (rc) {
            return fail("bench", rc);
        }
    }
    return 0;
}

static int cmd_test(as02_dev *dev)
{
    int bad = 0;
    uint32_t v;
    struct as02_sysmon s;
    unsigned char *out = malloc(AS02_MEMORY_BYTES), *in = malloc(AS02_MEMORY_BYTES);
    if (!out || !in) {
        free(out);
        free(in);
        return fail("test", -ENOMEM);
    }

#define STEP(name, cond)                                         \
    do {                                                         \
        int ok_ = (cond);                                        \
        printf("%s  %s\n", ok_ ? "ok  " : "FAIL", name);         \
        bad += !ok_;                                             \
    } while (0)

    STEP("identity (AS02 / pcie_dma)", as02_check_identity(dev) == 0);
    STEP("scratch register", !as02_write32(dev, AS02_REG_SCRATCH, 0x12345678) &&
                             !as02_read32(dev, AS02_REG_SCRATCH, &v) && v == 0x12345678);
    STEP("link up", !as02_read32(dev, AS02_REG_STATUS, &v) && (v & 1));
    STEP("SYSMON in range", !as02_read_sysmon(dev, &s) && s.temperature_c > 0 && s.temperature_c < 85 &&
                            s.vccint_v > 0.825 && s.vccint_v < 0.876);

    srand(1);
    for (size_t i = 0; i < AS02_MEMORY_BYTES; i++) {
        out[i] = (unsigned char)rand();
    }
    STEP("DMA write and read back 512 KiB",
         as02_dma_write(dev, 0, out, AS02_MEMORY_BYTES) == AS02_MEMORY_BYTES &&
         as02_dma_read(dev, 0, in, AS02_MEMORY_BYTES) == AS02_MEMORY_BYTES && !memcmp(out, in, AS02_MEMORY_BYTES));

    int unaligned_ok = 1;
    for (int i = 0; i < 20 && unaligned_ok; i++) {
        size_t len = 1 + (size_t)rand() % 65536;
        size_t addr = (size_t)rand() % (AS02_MEMORY_BYTES - len);
        unaligned_ok = as02_dma_write(dev, addr, out + addr, len) == (long)len &&
                       as02_dma_read(dev, addr, in, len) == (long)len && !memcmp(out + addr, in, len);
    }
    STEP("unaligned and random-length DMA", unaligned_ok);
#undef STEP

    free(out);
    free(in);
    printf("%s: as02dma self-test on %s\n", bad ? "FAIL" : "PASS", as02_name(dev));
    return bad ? 1 : 0;
}

int main(int argc, char **argv)
{
    const char *bdf = NULL;
    int mock = 0, i = 1;
    for (; i < argc && argv[i][0] == '-' && argv[i][1] == '-'; i++) {
        if (!strcmp(argv[i], "--mock")) {
            mock = 1;
        } else if (!strcmp(argv[i], "--device") && i + 1 < argc) {
            bdf = argv[++i];
        } else {
            fputs(usage, stderr);
            return 2;
        }
    }
    if (i >= argc) {
        fputs(usage, stderr);
        return 2;
    }
    const char *cmd = argv[i];
    char **arg = argv + i + 1;
    const int nargs = argc - i - 1;

    as02_dev *dev = NULL;
    int rc = mock ? as02_open_mock(&dev) : as02_open_vfio(&dev, bdf);
    if (rc) {
        return fail(bdf ? bdf : "open", rc);
    }

    unsigned long long a = 0, b = 0;
    int status = 2;
    if (!strcmp(cmd, "info") && nargs == 0) {
        status = cmd_info(dev);
    } else if (!strcmp(cmd, "read") && nargs == 1 && !parse_u32(arg[0], &a)) {
        uint32_t v;
        rc = as02_read32(dev, (uint32_t)a, &v);
        status = rc ? fail("read", rc) : (printf("0x%08x\n", v), 0);
    } else if (!strcmp(cmd, "write") && nargs == 2 && !parse_u32(arg[0], &a) && !parse_u32(arg[1], &b)) {
        rc = as02_write32(dev, (uint32_t)a, (uint32_t)b);
        status = rc ? fail("write", rc) : 0;
    } else if (!strcmp(cmd, "led") && nargs == 1 && !parse_u64(arg[0], &a) && a < 16) {
        rc = as02_write32(dev, AS02_REG_LED, (uint32_t)a);
        status = rc ? fail("led", rc) : 0;
    } else if (!strcmp(cmd, "h2c") && nargs == 2 && !parse_u64(arg[0], &a)) {
        status = cmd_h2c(dev, a, arg[1]);
    } else if (!strcmp(cmd, "c2h") && nargs == 3 && !parse_u64(arg[0], &a) && !parse_u64(arg[1], &b)) {
        status = cmd_c2h(dev, a, b, arg[2]);
    } else if (!strcmp(cmd, "bench") && nargs <= 1 && (nargs == 0 || !parse_u64(arg[0], &a))) {
        status = cmd_bench(dev, nargs ? (size_t)a : AS02_MEMORY_BYTES);
    } else if (!strcmp(cmd, "test") && nargs == 0) {
        status = cmd_test(dev);
    } else {
        fputs(usage, stderr);
    }
    as02_close(dev);
    return status;
}
