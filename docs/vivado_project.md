<!-- SPDX-License-Identifier: MIT -->
# Starting a Vivado GUI project

The examples build in Vivado batch mode. For your own design in the Vivado GUI, create a project that
already knows the board:

```bash
make new-project NAME=my_design DIR=~/work              # SystemVerilog top level
make new-project NAME=my_design DIR=~/work FLOW=bd      # IP integrator block design
vivado ~/work/my_design/my_design.xpr
```

From a running Vivado, use the Tcl console instead:

```tcl
source /path/to/AS02MC04-BSP/scripts/new_project.tcl
as02mc04::new_project -name my_design -dir ~/work -flow bd
```

## What you get

Both flows:

- part `xcku3p-ffvb676-1-e` and board part `as02mc04-bsp:as02mc04:part0:1.0`
  (from [`board/board_files`](../board/board_files), see [hardware.md](hardware.md#vivado-board-files))
- `config.xdc`: QSPI x4 boot settings, bitstream compression and over-temperature shutdown, so the
  bitstream can go straight into flash with [flashing.md](flashing.md)

**`rtl`** adds `src/<name>.sv`, a top level with the 100 MHz clock, the reset button and all nine LEDs, and
the matching constraint files (`clk_sys.xdc`, `led.xdc`, `button.xdc`). Add more ports by importing the
fragments you need from [`board/xdc`](../board/xdc); [pinout.md](pinout.md) lists every pin.

**`bd`** adds a block design built from the board interfaces, so it has no pin constraints of its own:

```
 sys_diff_clock ─▶ clk_wiz ─100 MHz─┬─▶ jtag_axi ─AXI4-Lite─▶ axi_gpio ─▶ led_4bits
 reset (SW1) ──▶ proc_sys_reset ────┘                          0x4000_0000
```

After programming, the LEDs can be set from the Hardware Manager Tcl console:

```tcl
create_hw_axi_txn led [get_hw_axis hw_axi_1] -type write -address 40000000 -data 0000000f
run_hw_axi [get_hw_axi_txns led]
```

To add peripherals, open the **Board** tab in the block design: drag an interface (the I2C buses, the
status LEDs, the SFP status inputs) onto the canvas and Vivado adds the IP with the pins already assigned.
The transceiver, PCIe and SFP high-speed pins are not board interfaces; configure them in the IP
(see [`examples/eth_sfp`](../examples/eth_sfp) and [`examples/pcie_dma`](../examples/pcie_dma)).

## Checking it

`make -C tests new_project` creates both flows in `tests/build/`, runs implementation and checks that
timing is met and every port has a pin ([evidence](evidence/m12_new_project.log)).
