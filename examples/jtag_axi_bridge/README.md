<!-- SPDX-License-Identifier: MIT -->
# jtag_axi_bridge: JTAG-to-AXI4 memory-mapped bridge

The smallest useful AXI design for the AS02MC04. AMD's JTAG-to-AXI master (full AXI4, bursts) drives a
64 KiB block-RAM AXI4 slave written in SystemVerilog ([`lib/rtl/bsp_axi4_ram.sv`](../../lib/rtl/bsp_axi4_ram.sv)).
Swap the RAM for your own AXI4 slave or interconnect, and you can read and write your design from the
Vivado Tcl console or from scripts. No PCIe or transceivers are used, so it is safe on any host or riser.

```
 Vivado hw_server ──JTAG──▶ jtag_axi_full (AXI4 master) ──AXI4──▶ bsp_axi4_ram (64 KiB @ 0x0, aliased every 64 KiB)
```

## Build, load, test

```bash
make                            # -> build/as02mc04_jtag_axi_bridge.bit
make program                    # load over JTAG
make -C ../../tests jtag_axi    # single, burst, 4 KiB-crossing and 64 KiB memory tests on hardware
```

## Scripting it

[`scripts/tcl/as02mc04_axi.tcl`](../../scripts/tcl/as02mc04_axi.tcl) wraps Vivado's `hw_axi` commands. It splits bursts at
256 beats and at 4 KiB boundaries, and it handles beat order in the `DATA` string (last beat is most significant):

```tcl
source scripts/tcl/as02mc04_hw.tcl
source scripts/tcl/as02mc04_axi.tcl
set dev [bsp::open_board]            ;# then program the bitstream, or use one that is already loaded
bsp::axi::use
bsp::axi::write 0x100 {0xCAFEF00D 0x12345678}
bsp::axi::read  0x100 2              ;# -> 3405705229 305419896
bsp::axi::memtest 0 65536            ;# -> number of mismatching words
```

The library works with any design that contains a JTAG-to-AXI master, including the AXI4-Lite one in
[blinky](../blinky).

## The RAM slave

`bsp_axi4_ram` supports INCR, FIXED and WRAP bursts up to 256 beats, narrow transfers, byte strobes and ID echo,
with one read and one write burst in flight. Read beats take 2 cycles, which is plenty for JTAG and register
access. It is covered by 5 cocotb tests in `lib/tb/test_bsp_axi4_ram.py`.

**Result on our board** ([evidence](../../docs/evidence/m4b_jtag_axi.log)): every check passes. A 64 KiB write
plus read-back takes about 1.2 s at 6 MHz TCK (about 110 KiB/s).
