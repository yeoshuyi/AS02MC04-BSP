<!-- SPDX-License-Identifier: MIT -->
# blinky: board bring-up and clock check

The first design to load on a new AS02MC04. It has no PCIe core, so the card shows up as an empty slot,
and it is also the basis of the POST-safe flash image.

| Feature | Detail |
|---------|--------|
| LEDs | `led_hb` blinks about 0.75 Hz, `led[3:0]` scan, `led_g` on, `sfp_led[n]` lit while a module is in cage n |
| Clock check | SFP 156.25 MHz and PCIe 100 MHz reference clocks counted against the 100 MHz system clock |
| Bank voltages | SYSMON VUSER0/1 monitor VCCO of HD banks 86 and 87 |
| Host access | AMD JTAG-to-AXI master → AXI4-Lite register block (`rtl/blinky_regs.sv`) |
| Build ID | `USR_ACCESS` = bitstream timestamp |

## Build, load, test

```bash
make                      # Vivado 2025.1 batch build -> build/as02mc04_blinky.bit
make program              # load over JTAG (volatile)
make -C ../../tests clocks  # program + check clocks, bank VCCO, register access
make sim                  # cocotb tests of the register block
```

## Register map (AXI4-Lite, 32-bit)

| Offset | Name | Access | Description |
|--------|------|--------|-------------|
| 0x00 | ID | RO | `0x41533032` ("AS02") |
| 0x04 | VERSION | RO | `0x00010000` |
| 0x08 | BUILD | RO | USR_ACCESS timestamp |
| 0x0C | SCRATCH | RW | |
| 0x10 | LED_CTRL | RW | `[31]` software override; `[3:0]` led, `[4]` led_r, `[5]` led_g, `[6]` led_hb, `[8:7]` sfp_led |
| 0x14 | UPTIME_LO | RO | system clock cycles since configuration; reading latches UPTIME_HI |
| 0x18 | UPTIME_HI | RO | |
| 0x1C | FREQ_SFP | RO | SFP reference clock in Hz (1 s gate) |
| 0x20 | FREQ_PCIE | RO | PCIe reference clock in Hz. Without a host REFCLK the open input picks up noise and reads a few MHz, not 0 ([evidence](../../docs/evidence/m2_clocks.log)) |
| 0x24 | FREQ_UPD | RO | completed gate windows |
| 0x28 | GPIO_IN | RO | `[0]` btn_reset, `[1]` pcie_perst_n, `[3:2]` sfp_mod_abs, `[5:4]` sfp_los, `[7:6]` sfp_tx_fault |

From the Vivado Tcl console, after `make program`:

```tcl
create_hw_axi_txn rd [get_hw_axis hw_axi_1] -address 0x1C -type read
run_hw_axi rd; get_property DATA [get_hw_axi_txns rd]   ;# SFP refclk in Hz (hex)
```
