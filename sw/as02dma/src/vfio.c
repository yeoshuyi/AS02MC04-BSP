// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// VFIO backend: the card is bound to vfio-pci, its BARs are mmap()ed and the DMA memory is pinned and
// mapped into the card's IOMMU domain. In VFIO no-IOMMU mode the engines get physical page addresses
// from /proc/self/pagemap instead (root only, no protection: for hosts without an IOMMU).

#define _GNU_SOURCE

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/mman.h>
#include <linux/vfio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "internal.h"

#define VFIO_IOVA_BASE  0x0000000100000000ull   /* anywhere the card can address; above 4 GiB on purpose */
#define PCI_COMMAND     0x04
#define PCI_COMMAND_MEMORY 0x2
#define PCI_COMMAND_MASTER 0x4

struct vfio {
    int container;
    int group;
    int device;
    int noiommu;
    volatile uint8_t *bar[2];       /* [0] AXI4-Lite user BAR, [1] XDMA registers */
    size_t bar_size[2];
};

static uint32_t mmio_read(volatile uint8_t *base, uint32_t addr)
{
    return *(volatile uint32_t *)(base + addr);
}

static void mmio_write(volatile uint8_t *base, uint32_t addr, uint32_t value)
{
    *(volatile uint32_t *)(base + addr) = value;
}

static uint32_t vfio_user_read(as02_dev *dev, uint32_t addr)
{
    return mmio_read(((struct vfio *)dev->backend)->bar[0], addr);
}

static void vfio_user_write(as02_dev *dev, uint32_t addr, uint32_t value)
{
    mmio_write(((struct vfio *)dev->backend)->bar[0], addr, value);
}

static uint32_t vfio_dma_read(as02_dev *dev, uint32_t addr)
{
    return mmio_read(((struct vfio *)dev->backend)->bar[1], addr);
}

static void vfio_dma_write(as02_dev *dev, uint32_t addr, uint32_t value)
{
    mmio_write(((struct vfio *)dev->backend)->bar[1], addr, value);
}

static void vfio_close(as02_dev *dev)
{
    struct vfio *v = dev->backend;
    if (!v) {
        return;
    }
    if (dev->dma_mem) {
        if (!v->noiommu && v->container >= 0) {
            struct vfio_iommu_type1_dma_unmap unmap = {
                .argsz = sizeof(unmap), .iova = dev->iova_base, .size = dev->dma_map_bytes,
            };
            ioctl(v->container, VFIO_IOMMU_UNMAP_DMA, &unmap);
        }
        munmap(dev->dma_mem, dev->dma_map_bytes);
    }
    for (int i = 0; i < 2; i++) {
        if (v->bar[i]) {
            munmap((void *)v->bar[i], v->bar_size[i]);
        }
    }
    if (v->device >= 0) {
        close(v->device);
    }
    if (v->group >= 0) {
        close(v->group);
    }
    if (v->container >= 0) {
        close(v->container);
    }
    free(v);
}

static const struct as02_ops vfio_ops = {
    .user_read = vfio_user_read,
    .user_write = vfio_user_write,
    .dma_read = vfio_dma_read,
    .dma_write = vfio_dma_write,
    .close = vfio_close,
};

static int read_hex(const char *path, unsigned *value)
{
    FILE *f = fopen(path, "r");
    if (!f) {
        return -errno;
    }
    int ok = fscanf(f, "%x", value) == 1;
    fclose(f);
    return ok ? 0 : -EIO;
}

// First 10ee:9038 function in sysfs.
static int find_card(char *bdf, size_t size)
{
    DIR *d = opendir("/sys/bus/pci/devices");
    if (!d) {
        return -errno;
    }
    int rc = -ENODEV;
    for (struct dirent *e; (e = readdir(d));) {
        char path[PATH_MAX];
        unsigned vendor, device;
        if (e->d_name[0] == '.') {
            continue;
        }
        snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/vendor", e->d_name);
        if (read_hex(path, &vendor) || vendor != AS02_VENDOR_ID) {
            continue;
        }
        snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/device", e->d_name);
        if (!read_hex(path, &device) && device == AS02_DEVICE_ID && strlen(e->d_name) < size) {
            memcpy(bdf, e->d_name, strlen(e->d_name) + 1);
            rc = 0;
            break;
        }
    }
    closedir(d);
    return rc;
}

static int open_group(struct vfio *v, const char *bdf)
{
    char link[PATH_MAX], target[PATH_MAX], path[64];
    snprintf(link, sizeof(link), "/sys/bus/pci/devices/%s/iommu_group", bdf);
    ssize_t n = readlink(link, target, sizeof(target) - 1);
    if (n < 0) {
        return -errno;      // not bound to vfio-pci, or no IOMMU group at all
    }
    target[n] = '\0';
    const char *group = strrchr(target, '/') ? strrchr(target, '/') + 1 : target;

    if (strlen(group) > 16) {
        return -ENAMETOOLONG;
    }
    snprintf(path, sizeof(path), "/dev/vfio/%.16s", group);
    v->group = open(path, O_RDWR);
    if (v->group < 0) {
        // Report why the normal node failed (EACCES: no permission on it) unless it does not exist
        // and a no-IOMMU node might.
        const int err = errno;
        if (err != ENOENT) {
            return -err;
        }
        snprintf(path, sizeof(path), "/dev/vfio/noiommu-%.16s", group);
        v->group = open(path, O_RDWR);
        if (v->group < 0) {
            return -errno;
        }
        v->noiommu = 1;
    }
    struct vfio_group_status status = {.argsz = sizeof(status)};
    if (ioctl(v->group, VFIO_GROUP_GET_STATUS, &status) || !(status.flags & VFIO_GROUP_FLAGS_VIABLE)) {
        return -EBUSY;      // another device in the group is still bound to a kernel driver
    }
    if (ioctl(v->group, VFIO_GROUP_SET_CONTAINER, &v->container)) {
        return -errno;
    }
    int type = v->noiommu ? VFIO_NOIOMMU_IOMMU
             : ioctl(v->container, VFIO_CHECK_EXTENSION, VFIO_TYPE1v2_IOMMU) > 0 ? VFIO_TYPE1v2_IOMMU
             : VFIO_TYPE1_IOMMU;
    return ioctl(v->container, VFIO_SET_IOMMU, type) ? -errno : 0;
}

// Map the two memory BARs; the XDMA one is recognised by its register block identifier.
static int map_bars(struct vfio *v, as02_dev *dev)
{
    int found = 0;
    for (unsigned i = VFIO_PCI_BAR0_REGION_INDEX; i <= VFIO_PCI_BAR5_REGION_INDEX && found < 2; i++) {
        struct vfio_region_info info = {.argsz = sizeof(info), .index = i};
        if (ioctl(v->device, VFIO_DEVICE_GET_REGION_INFO, &info) || !info.size ||
            !(info.flags & VFIO_REGION_INFO_FLAG_MMAP)) {
            continue;
        }
        void *p = mmap(NULL, info.size, PROT_READ | PROT_WRITE, MAP_SHARED, v->device, (off_t)info.offset);
        if (p == MAP_FAILED) {
            return -errno;
        }
        uint32_t id = mmio_read(p, XDMA_H2C_CHANNEL + XDMA_CH_IDENTIFIER);
        int slot = ((id & XDMA_ID_MASK) == XDMA_ID_VALUE && XDMA_ID_TARGET(id) == 0) ? 1 : 0;
        if (v->bar[slot]) {
            munmap(p, info.size);
            continue;
        }
        v->bar[slot] = p;
        v->bar_size[slot] = info.size;
        found++;
    }
    if (!v->bar[0] || !v->bar[1]) {
        return -ENODEV;
    }
    dev->user_bar_bytes = (uint32_t)v->bar_size[0];
    dev->dma_bar_bytes = (uint32_t)v->bar_size[1];
    return 0;
}

static int enable_bus_master(struct vfio *v)
{
    struct vfio_region_info cfg = {.argsz = sizeof(cfg), .index = VFIO_PCI_CONFIG_REGION_INDEX};
    uint16_t cmd;
    if (ioctl(v->device, VFIO_DEVICE_GET_REGION_INFO, &cfg) ||
        pread(v->device, &cmd, sizeof(cmd), (off_t)(cfg.offset + PCI_COMMAND)) != sizeof(cmd)) {
        return -EIO;
    }
    cmd |= PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER;
    return pwrite(v->device, &cmd, sizeof(cmd), (off_t)(cfg.offset + PCI_COMMAND)) == sizeof(cmd) ? 0 : -EIO;
}

// Physical address of every page of the DMA memory (no-IOMMU mode); needs CAP_SYS_ADMIN.
static int physical_pages(as02_dev *dev)
{
    const size_t pages = AS02_DMA_BYTES / AS02_PAGE_SIZE;
    int fd = open("/proc/self/pagemap", O_RDONLY);
    if (fd < 0) {
        return -errno;
    }
    dev->page_iova = calloc(pages, sizeof(*dev->page_iova));
    int rc = dev->page_iova ? 0 : -ENOMEM;
    for (size_t i = 0; !rc && i < pages; i++) {
        uint64_t entry;
        off_t at = (off_t)(((uintptr_t)dev->dma_mem / AS02_PAGE_SIZE + i) * sizeof(entry));
        if (pread(fd, &entry, sizeof(entry), at) != sizeof(entry)) {
            rc = -EIO;
        } else if (!(entry >> 63) || !(entry & ((1ull << 55) - 1))) {
            rc = -EPERM;    // page not present, or PFNs hidden from unprivileged readers
        } else {
            dev->page_iova[i] = (entry & ((1ull << 55) - 1)) * AS02_PAGE_SIZE;
        }
    }
    close(fd);
    // Physically contiguous memory (a hugepage) needs no per-page split: one descriptor per transfer.
    bool contiguous = !rc;
    for (size_t i = 1; contiguous && i < pages; i++) {
        contiguous = dev->page_iova[i] == dev->page_iova[0] + i * AS02_PAGE_SIZE;
    }
    if (contiguous) {
        dev->iova_base = dev->page_iova[0];
        free(dev->page_iova);
        dev->page_iova = NULL;
    }
    return rc;
}

// One 2 MiB hugepage if the system has any free (one IOMMU entry, physically contiguous), otherwise
// ordinary pages. Either way the memory is populated and locked.
static void *alloc_dma_memory(size_t *bytes)
{
    const int flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE | MAP_LOCKED;
    const size_t huge = 2u * 1024u * 1024u;
    void *p = mmap(NULL, huge, PROT_READ | PROT_WRITE, flags | MAP_HUGETLB | MAP_HUGE_2MB, -1, 0);
    if (p != MAP_FAILED) {
        *bytes = huge;
        return p;
    }
    *bytes = AS02_DMA_BYTES;
    return mmap(NULL, AS02_DMA_BYTES, PROT_READ | PROT_WRITE, flags, -1, 0);
}

static int map_dma_memory(struct vfio *v, as02_dev *dev)
{
    size_t bytes;
    void *p = alloc_dma_memory(&bytes);
    if (p == MAP_FAILED) {
        return -errno;
    }
    dev->dma_mem = p;
    dev->dma_map_bytes = bytes;
    if (v->noiommu) {
        return physical_pages(dev);
    }
    struct vfio_iommu_type1_dma_map map = {
        .argsz = sizeof(map),
        .flags = VFIO_DMA_MAP_FLAG_READ | VFIO_DMA_MAP_FLAG_WRITE,
        .vaddr = (uintptr_t)p,
        .iova = VFIO_IOVA_BASE,
        .size = bytes,
    };
    if (ioctl(v->container, VFIO_IOMMU_MAP_DMA, &map)) {
        return -errno;
    }
    dev->iova_base = VFIO_IOVA_BASE;
    return 0;
}

int as02_open_vfio(as02_dev **out, const char *bdf)
{
    char found[64];
    if (!bdf) {
        int rc = find_card(found, sizeof(found));
        if (rc) {
            return rc;
        }
        bdf = found;
    }
    struct vfio *v = calloc(1, sizeof(*v));
    as02_dev *dev = v ? as02_alloc(&vfio_ops, v) : NULL;
    if (!dev) {
        free(v);
        return -ENOMEM;
    }
    v->group = v->device = -1;
    snprintf(dev->name, sizeof(dev->name), "%.40s", bdf);

    int rc = 0;
    v->container = open("/dev/vfio/vfio", O_RDWR);
    if (v->container < 0) {
        rc = -errno;
    } else if (ioctl(v->container, VFIO_GET_API_VERSION) != VFIO_API_VERSION) {
        rc = -EINVAL;
    }
    if (!rc) {
        rc = open_group(v, bdf);
    }
    if (!rc) {
        v->device = ioctl(v->group, VFIO_GROUP_GET_DEVICE_FD, bdf);
        rc = v->device < 0 ? -errno : 0;
    }
    if (!rc) {
        rc = map_bars(v, dev);
    }
    if (!rc) {
        rc = enable_bus_master(v);
    }
    if (!rc) {
        rc = map_dma_memory(v, dev);
    }
    if (rc) {
        as02_close(dev);
        return rc;
    }
    if (v->noiommu) {
        snprintf(dev->name, sizeof(dev->name), "%.40s (no-IOMMU)", bdf);
    }
    *out = dev;
    return 0;
}
