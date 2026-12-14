<!-- SPDX-License-Identifier: MIT -->
# PCIe bring-up in a host

This page records how [`examples/pcie_dma`](../examples/pcie_dma) was brought up in a real PCIe slot, what
went wrong, and how each problem was found. It is written for the next person who puts an AS02MC04 in a
host and gets a link that looks healthy but does not work.

## Result

Measured on 2026-12-14. The `as02dma` output is in [evidence/pcie_host_dma.log](evidence/pcie_host_dma.log)
and the JTAG board tests from the same day in [evidence/hw_tests_2026-12-14.log](evidence/hw_tests_2026-12-14.log).
Statements marked *(not logged)* were read on the host during the bring-up, but no log was saved.

| Item | Value |
|---|---|
| Host | Intel Core i7-8700K desktop, CPU x16 slot (root port 00:01.0), Proxmox VE |
| Access | card passed to a KVM guest with `vfio-pci`; [`sw/as02dma`](../sw/as02dma) in VFIO no-IOMMU mode |
| Link | 8 GT/s, x4 (the card offers x8; see [Link width](#link-width)) |
| `as02dma test` | PASS: identity, scratch register, link, SYSMON, 512 KiB write and read-back, unaligned DMA |
| Throughput, 512 KiB transfers | 2635 MB/s host to card, 2350 MB/s card to host |
| Latency, 64-byte transfers | median 5.4 us host to card, 4.8 us card to host |
| [`sw/as02web`](../sw/as02web) | status, LEDs, telemetry and DMA test from a browser against the card *(not logged)* |

2 MiB huge pages gave the same throughput as 4 KiB pages at this link width *(not logged)*.

## Getting the design onto the bus

The FPGA must hold a PCIe design when the host scans the bus. Loading pcie_dma over JTAG into a running
host works, but the host does not see the card until it scans again:

```bash
echo 1 | sudo tee /sys/bus/pci/devices/0000:01:00.0/remove     # if an old copy of the card is listed
echo 1 | sudo tee /sys/bus/pci/rescan
lspci -nn -d 10ee:                                             # Memory controller [0580]: ... [10ee:9038]
```

Each JTAG load takes the link down and clears the card's configuration space, so the BAR addresses and the
command register are lost. Rescan after every load.

### Through a virtual machine

On a host that runs virtual machines, the card can be passed to a guest with `vfio-pci`. Two things matter:

- **Unplug the card from the guest before loading a bitstream.** The load takes the link down. With the card
  attached to a running guest, QEMU sees a PCIe error on an assigned device and may stop the guest. In the
  QEMU monitor (`qm monitor <vmid>` on Proxmox), `device_del <id>` unplugs it and `device_add
  vfio-pci,host=0000:01:00.0,id=<id>,bus=pci.0,addr=<slot>` puts it back after the rescan. `info pci` lists
  the ids. The ids of a multi-function device have a `.0`, `.1` suffix, so check which one is the
  `10ee:9038` entry.
- **A guest without a virtual IOMMU needs no-IOMMU mode.** `modprobe vfio enable_unsafe_noiommu_mode=1`
  before binding the card. The driver detects the mode by itself. No-IOMMU taints the guest kernel and lets
  the card DMA anywhere in guest memory, so use it on test systems only.

## Diagnosis, in order

The card enumerated with the right IDs, the BARs were assigned, the link was up at 8 GT/s, and every read of
either BAR returned `0xFFFFFFFF`. These steps found the cause. Each one rules out a layer; stop at the
first one that fails.

| Step | Command (host) | Healthy result |
|---|---|---|
| 1. The card holds its BARs | `setpci -s 01:00.0 COMMAND BASE_ADDRESS_0 BASE_ADDRESS_1` | `Mem` bit set, the addresses from `lspci` |
| 2. **The root port forwards memory to it** | `setpci -s <root port> MEMORY_BASE MEMORY_LIMIT` | a window that contains the BARs (below) |
| 3. A BAR read from the host, outside any guest | map `/sys/bus/pci/devices/0000:01:00.0/resource1` and read offset 0 | `0x1fc00006` at offset 0 (DMA engine) |
| 4. The link is not the problem | retrain at 2.5 GT/s: `setpci -s <root port> CAP_EXP+30.w=0001:000f` then `CAP_EXP+10.w=0020:0020` | the read result does not depend on speed; restore with `CAP_EXP+30.w=0003:000f` and retrain again |
| 5. The design receives requests | logic analyser on the hard block's request stream (below) | a request appears for every read |

`lspci -s 01:00.0 -vv | grep Region` is not enough for step 1, and `lspci -s <root port> -vv` is not enough
for step 2. For both, `lspci` can print the addresses the kernel assigned rather than what the registers
hold now. `setpci` reads the registers.

To find the root port: `basename $(dirname $(readlink -f /sys/bus/pci/devices/0000:01:00.0))`.

## Root cause: closed root port memory window

The root port is a PCI-to-PCI bridge. It passes a memory request to the card only if the address falls in
its non-prefetchable memory window, set by `MEMORY_BASE` and `MEMORY_LIMIT` (configuration offsets 0x20 and
0x22). Each register holds address bits 31:20 in its bits 15:4, and bits 3:0 read as zero, so the window is
`MEMORY_BASE << 16` to `(MEMORY_LIMIT << 16) | 0xFFFFF`. A base above the limit means the window is closed.

What the registers held *(not logged)*:

| | `MEMORY_BASE` | `MEMORY_LIMIT` | Window |
|---|---|---|---|
| Root port 00:01.0, read with `setpci` | `fff0` | `0000` | closed |
| Assigned by the kernel at boot (`dmesg`, `lspci`) | `c880` | `c880` | `0xC8800000-0xC88FFFFF` |

Both pcie_dma BARs (`0xC8800000` and `0xC8810000`) are 32-bit non-prefetchable, so they depend on that window
alone. With it closed, the root port did not forward the reads, and the root complex completed each one as
an unsupported request, which the CPU sees as all ones. Configuration
requests are routed by bus number, not by these windows, which is why enumeration, the IDs and the BAR
registers all looked correct.

The fix was to write the window the kernel had assigned:

```bash
setpci -s 00:01.0 MEMORY_BASE=c880 MEMORY_LIMIT=c880
```

The first BAR read after that returned the design ID, and `as02dma test` passed.

The kernel log shows the window being assigned at boot, so something closed it afterwards. Between boot and
the fix, the card was reloaded over JTAG several times, reset by `vfio-pci` when the guest started, and its
link was retrained by hand. Which of these closed the window has not been established yet.

### What the logic analyser showed

Before the window was found, a debug build of pcie_dma with an ILA ruled out the design. The probes were the
BAR0 AXI4-Lite channels and these outputs of the PCIE40E4 hard block: `cfg_ltssm_state`,
`cfg_negotiated_width`, `cfg_current_speed`, `cfg_phy_link_status`, `cfg_function_status`, the
`m_axis_cq` request stream (into the XDMA) and the `s_axis_cc` completion stream (out of it). The probes
showed:

- The LTSSM was in L0 (0x10), at x4 and 8 GT/s, data link layer up. The XDMA was out of reset and its clock
  was running.
- After the guest set the command register, `cfg_function_status` showed memory space enabled (0x2).
- A BAR read produced no request on `m_axis_cq`. The request never reached the FPGA.

A link in L0 with memory space enabled, yet no request arriving, points upstream of the card, which led to
step 2.

## Link width

In every logged training in this host the card came up at x4, not x8. Both ends report it: the root port is
capable of x16, the card of x8, and `LnkSta` on both says x4. Other observations on the same card:

- The link came up at 2.5 GT/s x4 on the first day and at 8 GT/s x4 later. The operator recalls one manual
  retrain that reached x8; that was not logged and has not been repeated.
- `lspci` lists lane errors on all eight lanes *(not logged)*, and the hard block's `cfg_local_error_out`
  reports a physical layer error continuously (seen in the ILA capture).
- Chester Gillon's [notes on the AS02MC04](https://gist.github.com/Chester-Gillon/765d6286b1c34c7dc26a7b4c4dd0c48c)
  record x8 only on an Intel DH67BL board, at 2.5 GT/s (retrainable to 5 GT/s), and 8 GT/s x4 on HP Z6 G4
  and Z4 G4 workstations, even with the slot bifurcation set to x8. Several other hosts and slots did not
  enumerate the card at all. Changing the lane order decided whether the card enumerated on the Z4 G4, but
  never gave x8, and enabling the XDMA lane reversal option did not change the generated RTL.
- The lane placement used here (lane 0 on GTY X0Y7, quad 225, lane 7 on X0Y0) matches the board pinout and
  the constraints in [taxi](https://github.com/fpganinja/taxi) and
  [quake0day/alibaba-as02mc04-corundum](https://github.com/quake0day/alibaba-as02mc04-corundum). That port's
  README expects Gen3 x8 after a cold boot from flash and 2.5 GT/s x4 when the FPGA is loaded over JTAG;
  neither is backed by a published measurement.

So x4 at Gen3 looks like a property of the card, or of how hosts train with it, rather than of this design.
That is an inference: no cause has been measured, and the unlogged x8 retrain above, if real, would mean the
lanes can work at x8 in this host. Testing a cold boot from flash, where the FPGA is
configured before the first link training, is the open experiment. x4 at Gen3 carries about 3.9 GB/s,
more than the 2.6 GB/s measured here.

## Other problems found on the way

- **Class code.** In Advanced mode the XDMA defaults to class 07/00/01, a 16450 serial port. Linux's `8250_pci`
  driver can claim a device of that class when nothing else is bound. pcie_dma now sets 05/80/00, other memory
  controller.
- **Spread-spectrum reference clock.** The slot's 100 MHz reference measured 99.769 MHz (-2312 ppm), which
  is within the PCIe CEM window for down-spread clocking. `make -C tests clocks` accepts it
  ([log](evidence/hw_tests_2026-12-14.log)).
- **Idle D3.** `vfio-pci` puts an idle device into D3hot by default. The guest here loads `vfio_pci` with
  `disable_idle_d3=1`, which keeps the card in D0 between runs and removes one variable while debugging.

## Hosts tried

| Host | Slot | Link | DMA | Notes |
|---|---|---|---|---|
| Intel Core i7-8700K, Proxmox VE, KVM guest | CPU x16 | 8 GT/s x4 | works | root port window had to be reopened by hand |

Results from other hosts are welcome as pull requests to this table.
