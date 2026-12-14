<!-- SPDX-License-Identifier: MIT -->
# as02dma: kernel-bypass driver for the PCIe DMA example

A userspace driver for [`examples/pcie_dma`](../../examples/pcie_dma). The card is handed to the kernel's
generic `vfio-pci` driver. `libas02dma` then maps the card's BARs into the process and drives the XDMA
scatter-gather engines itself. DMA buffers are mapped through the IOMMU, so the card can only reach the
library's own buffer. No kernel module needs to be built or loaded, and a crash cannot take the kernel down.

| | |
|---|---|
| `include/as02dma.h` | C API: registers, SYSMON, `as02_dma_write` / `as02_dma_read` |
| `build/libas02dma.{a,so}` | the library |
| `build/as02dma` | command-line tool |
| `--mock` | in-memory model of the card (registers, SYSMON, both DMA engines, 512 KiB) for tests and trying the tools |

## Build and test

```bash
make            # needs a C11 compiler and Linux headers; no other dependencies
make test       # unit tests and the self-test against the mock card (no hardware, no root)
```

## Using it with the card

1. Load the pcie_dma bitstream and make sure the card is enumerated (`lspci -d 10ee:9038`); see the
   [example README](../../examples/pcie_dma/README.md#running-it-in-a-host).
2. Enable the IOMMU if it is not on already: add `intel_iommu=on` (Intel) or `amd_iommu=on` (AMD) to the kernel
   command line and reboot. `ls /sys/kernel/iommu_groups` should list groups.
3. Bind the card to `vfio-pci` (replace the address with yours):

   ```bash
   BDF=0000:01:00.0
   sudo modprobe vfio-pci
   echo $BDF | sudo tee /sys/bus/pci/devices/$BDF/driver/unbind     # only if another driver has it
   echo vfio-pci | sudo tee /sys/bus/pci/devices/$BDF/driver_override
   echo $BDF | sudo tee /sys/bus/pci/drivers_probe
   ```

   To run as a normal user, give that user the group's device node:
   `sudo chown $USER /dev/vfio/$(basename $(readlink /sys/bus/pci/devices/$BDF/iommu_group))`.
   The DMA buffer is locked in memory, so raise `ulimit -l` (memlock) to at least 2 MiB.
4. Run the tool:

   ```bash
   build/as02dma info                  # identity, link, LEDs, temperature and supplies
   build/as02dma test                  # self-test: registers, SYSMON, 512 KiB and random DMA; prints PASS
   build/as02dma bench                 # DMA throughput, and 64-byte latency (min/median/p99/max)
   build/as02dma led 5
   build/as02dma h2c 0x0 image.bin && build/as02dma c2h 0x0 4096 - | xxd | head
   ```

   With more than one card, pick one with `--device 0000:01:00.0`.

### Hosts without an IOMMU

VFIO also has an unsafe no-IOMMU mode: `sudo modprobe vfio enable_unsafe_noiommu_mode=1` before binding. The
library then gives the engines physical page addresses (from `/proc/self/pagemap`, which needs root) and
splits every transfer at 4 KiB page boundaries. The card can then reach all of host memory. Use this mode
only on a test machine.

## How it works

- `as02_open_vfio` finds the card's IOMMU group, attaches it to a VFIO container, and maps both memory
  BARs. It recognises the XDMA register BAR by its identifier (`0x1FC0xxxx`), so the BAR order does not
  matter. It then enables bus mastering and pins a 1 MiB DMA buffer plus a descriptor area at a fixed bus
  address. The buffer comes from one 2 MiB hugepage when the system has one free
  (`echo 8 | sudo tee /proc/sys/vm/nr_hugepages`), so it needs a single IOMMU entry and, in no-IOMMU mode,
  is physically contiguous (one descriptor per transfer instead of one per 4 KiB page). Without hugepages it
  falls back to ordinary pages.
- Each transfer is copied through that buffer. The library writes the XDMA descriptor list (one
  descriptor, or one per page in no-IOMMU mode), points the channel's SGDMA registers at it, sets the run
  bit and polls the channel status (AMD PG195). The engine's error bits and its completed-descriptor
  count are both checked.
- If a transfer doesn't finish in time, the library clears the run bit and waits for the engine to go idle
  before returning `-ETIMEDOUT`, so nothing can land in the buffer afterwards. If the engine won't stop,
  it returns `-EIO` and refuses all further DMA on that handle; reload the bitstream before trying again.
- `as02_read_engine32` reads any XDMA register for diagnostics, except the channel status registers that
  clear on read (offset 0x44): reading those would lose the status of a running transfer.
- There are no interrupts. Polling keeps the driver small, and a busy-wait costs nothing extra for a
  self-test or a benchmark.

## Python and GUI

[`python/as02dma.py`](python/as02dma.py) wraps the library with ctypes. The desktop GUI
[`sw/as02gui`](../as02gui) is built on it.

## Status

The library and tool are tested against the mock card, in CI as well, including with AddressSanitizer
and UBSan. On the real card, in a KVM guest in VFIO no-IOMMU mode, `as02dma test` passes and `as02dma
bench` measures 2.6 GB/s host to card and 2.3 GB/s card to host over an 8 GT/s x4 link
([log](../../docs/evidence/pcie_host_dma.log)). The kernel-driver route
([dma_ip_drivers] with [`scripts/pcie_dma_test.py`](../../scripts/pcie_dma_test.py)) remains as an
alternative.

[dma_ip_drivers]: https://github.com/Xilinx/dma_ip_drivers
