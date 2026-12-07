<!-- SPDX-License-Identifier: MIT -->
# Design guide: the KU3P on the AS02MC04

What the KU3P fabric has, what it doesn't, and how to write RTL that maps well onto it. If you're coming
from Intel parts or ASIC work, a few habits (asynchronous resets everywhere, relying on hyper-registers)
don't carry over. The numbers in the tables were measured with Vivado 2025.1 on
`xcku3p-ffvb676-1-e` (`make -C tests design_guide`, [evidence](evidence/m15_design_guide.log)). The
experiment sources are in [`tests/design_guide/rtl`](../tests/design_guide/rtl). Each case is placed and
routed out of context, so absolute slack values will differ inside a full design; the comparisons hold.
Everything else cites the AMD user guide it comes from.

- [The chip at a glance](#the-chip-at-a-glance)
- [Flip-flops and resets](#flip-flops-and-resets)
- [Shift registers and LUT RAM](#shift-registers-and-lut-ram)
- [Block RAM and UltraRAM](#block-ram-and-ultraram)
- [DSP slices](#dsp-slices)
- [Hyper-registers? Retiming instead](#hyper-registers-retiming-instead)
- [Clocking](#clocking)
- [I/O banks on this board](#io-banks-on-this-board)
- [Transceivers and hard blocks](#transceivers-and-hard-blocks)
- [Checklist](#checklist)

## The chip at a glance

Resources reported by Vivado for `xcku3p-ffvb676-1-e`:

| Resource | Count | Notes |
|---|---|---|
| CLB LUTs / flip-flops | 162,720 / 325,440 | 8 LUT6 + 16 FF + CARRY8 per CLB (UG574) |
| Block RAM | 360 × 36 Kb (12.7 Mb) | RAMB36E2, or 720 × RAMB18E2 (UG573) |
| UltraRAM | 48 × 288 Kb (13.5 Mb) | 4K × 72, synchronous only (UG573) |
| DSP slices | 1,368 DSP48E2 | 27 × 18 multiplier, pre-adder, 48-bit ALU (UG579) |
| Clocking | 4 MMCM, 8 PLL, 112 BUFGCE | 16 clock regions, 4 × 4 (UG572) |
| Transceivers | 16 GTY in quads 224–227 | |
| Hard blocks | 1 PCIE40E4 (Gen3 x16), 1 CMACE4 (100G Ethernet), SYSMONE4 | |

It is a **single die**: there are no SLR crossings, so the SLR-related advice in UG949 (Laguna registers,
SLL budgets) does not apply.

There is **no external DRAM** on this board ([hardware.md](hardware.md#memory)), so all memory is on chip:
about 3.3 MiB in total, split between block RAM and UltraRAM. Plan buffers around that from the start.

## Flip-flops and resets

Every CLB flip-flop has a clock enable and one set/reset input. Each flip-flop's primitive decides what
that input does (UG574):

| Primitive | Reset type | Inferred from |
|---|---|---|
| FDRE / FDSE | synchronous reset / set | `if (rst)` inside `always_ff @(posedge clk)` |
| FDCE / FDPE | asynchronous clear / preset | `always_ff @(posedge clk or posedge rst)` |

So yes, every flip-flop *can* have a reset. The question is whether it *should*.

**Initial values are free.** Configuration loads every flip-flop and RAM with its initial value (global
set/reset at start-up). `logic [7:0] count = '0;` costs no logic and needs no reset to be correct after
configuration. UG949 recommends resetting only what needs it, typically control state such as FSMs,
valid flags and counters, and leaving datapath registers without a reset.

**Prefer synchronous, active-high resets.** The DSP, block RAM and UltraRAM registers only have synchronous
resets. An asynchronous reset therefore keeps registers out of those blocks and in the fabric. Measured:

| Case | Reset | Fabric FF | Absorbed into the block | Slack |
|---|---|---|---|---|
| DSP 27 × 18 MAC, fully pipelined, 625 MHz | none | 0 | A, B, M, P registers | +0.445 ns |
| | synchronous | 0 | A, B, M, P registers | +0.445 ns |
| | **asynchronous** | **94** (+95 LUTs) | P register only | **−0.562 ns** |
| 4K × 72 block RAM read with output register, 500 MHz | none | 12 | output register in all 8 RAMs | +0.756 ns |
| | synchronous | 12 | output register in all 8 RAMs | +0.756 ns |
| | **asynchronous** | **84** | none | +0.570 ns |

(The 12 flip-flops are the read-address register, present in every case.)

**Mind the control sets.** Flip-flops packed together share their clock, set/reset and clock enable. A
CLB has two clocks and two set/resets (one each per 8 flip-flops) and four clock enables (UG574; the
device model shows pins `CLK1/2`, `SRST1/2` and `CKEN1–4` on every slice). Many small groups
with unique enable or reset signals waste flip-flops and make placement harder. Check with
`report_control_sets -verbose`, and see the control-set guidelines in UG949. Avoid mixing synchronous and asynchronous resets on one signal, and avoid gating
enables per bit.

**Synchronise the reset release.** An asynchronous reset input (such as the SW1 button) still needs a
synchroniser before it is used as a synchronous reset, as in the
[new-project template](vivado_project.md#what-you-get).

## Shift registers and LUT RAM

LUTs in SLICEM columns can be 32-bit shift registers (SRLC32E) or 64-bit distributed RAM (UG574).
Delay lines, FIFO storage and small coefficient tables map there without using flip-flops.

A common rule of thumb says a reset prevents SRL inference. Vivado 2025.1 is smarter than that. For a
32-deep, 32-bit delay line:

| Reset | SRLs | LUTs | FFs | How |
|---|---|---|---|---|
| none | 32 | 0 | 64 | SRLs, with the first and last stages in flip-flops for timing |
| synchronous | 32 | 32 | 95 | SRLs plus a 31-stage, 1-bit "time since reset" chain that masks the output |
| asynchronous | 32 | 32 | 95 | the same, with 63 FDCE |

The reset still costs 31 flip-flops and 32 LUTs. It is cheap, but if the data never needs to be cleared,
leave the reset off.

## Block RAM and UltraRAM

- **Use the output register.** Each RAMB36E2/RAMB18E2 has an optional output register (`DOA_REG`/`DOB_REG`),
  and URAM288 has `OREG`. Write the RAM read with a second register stage and *no asynchronous reset*;
  Vivado absorbs it (table above). Budget two cycles of read latency. Without it, the array's
  clock-to-output delay (much longer than that of the output register, DS922) lands in the next path.
  At 500 MHz in our experiment the limiting path was elsewhere (both variants +0.756 ns), but the
  register costs nothing.
- **UltraRAM** is 4K × 72 and only synchronous, and it cannot be preloaded from the bitstream (it has no
  per-word `INIT` contents, UG573), so ROMs and lookup tables belong in block RAM. Use it for large buffers; [`bsp_axi4_ram`](../lib/rtl/bsp_axi4_ram.sv) with
  `RAM_STYLE("ultra")` maps 512 KiB onto 16 URAMs in [`board_mgmt`](../examples/board_mgmt) and
  [`pcie_dma`](../examples/pcie_dma). Deep URAM memories cascade within a column; let Vivado do it
  (`synth_design -max_uram_cascade_height`).
- **`ram_style` takes a literal, not a parameter.** Choose between styles with generate branches, as
  `bsp_axi4_ram` does.

## DSP slices

The DSP48E2 has registers on its inputs (A/B, plus the pre-adder D/AD), after the multiplier (M) and on the
output (P). They only help when the RTL has registers in matching places:

| Pipeline in RTL (27 × 18 MAC, 625 MHz) | DSP registers used | Slack |
|---|---|---|
| accumulator only | P | −0.163 ns |
| + input registers | A, B, P | −0.306 ns |
| + input and multiplier registers | A, B, M, P | **+0.445 ns** |

Only the fully pipelined version meets timing at 625 MHz on the −1 grade. Without the multiplier register
(MREG), the multiply and the add still share one cycle. Write MAC-style code with these three stages and a
synchronous reset (or none), and keep the accumulator inside the DSP (`acc <= acc + m`).

## Hyper-registers? Retiming instead

Intel's Stratix 10 and Agilex (HyperFlex) have **Hyper-Registers**: optional registers in every routing
segment, which the tools use to retime a design after placement. **UltraScale+ has no registers in its
routing.** Every register is a CLB flip-flop or a register inside a hard block. The equivalents here are:

1. **Register retiming in synthesis** (`synth_design -global_retiming on`). Synthesis moves registers
   across LUTs and carry chains to balance paths. It needs the clock constraint at synthesis time: without
   it Vivado prints `No global retiming is needed without any clock constraint` and does nothing.
2. **Retiming after placement** (`phys_opt_design -retime`), which works on real placement delays.
3. **Hard-block registers**: the DSP, block RAM and UltraRAM pipeline registers above. These are the
   closest thing to "free" registers on this chip.

To retime, add spare register stages after a deep cloud of logic and let the tools move them. Measured,
with three spare stages:

| Logic | No retiming | `phys_opt_design -retime` | `synth_design -global_retiming on` |
|---|---|---|---|
| Sum of 16 × 32-bit inputs (carry chains), 400 MHz | −0.648 ns | −0.388 ns | **+0.375 ns** (448 regs → 722 FF total) |
| 8 rounds of a 64-bit rotate/XOR/AND mix (LUTs only), 500 MHz | −0.928 ns | −0.059 ns | **+0.509 ns** |

Two catches:

- **Spare pipeline registers get packed into SRLs.** Three plain register stages with no logic between
  them look like a shift register, and Vivado packs them into SRLs, where they can no longer be retimed.
  Mark them `(* shreg_extract = "no" *)`, as in
  [`dg_retime.sv`](../tests/design_guide/rtl/dg_retime.sv).
- Retimed registers get new names, so constraints and debug probes that name them may need updating.
  The constraints must reach synthesis (in a project, keep the XDC in the `constrs_1` set used for
  synthesis).

## Clocking

- **MMCMs and PLLs are all in the left column (X0Y0–X0Y3), next to the HP banks.** The 100 MHz board clock
  (E18/D18) is in HP bank 67, clock region X0Y3, so it can drive an MMCM on dedicated routing. Clocks
  entering on the 3.3 V HD banks (86, 87) are in column X1, which has no MMCM or PLL. Use them only for
  slow signals.
- **Transceiver clocks use BUFG_GT.** The GTY quads and the PCIe block are in the right column (X3). Clocks
  derived from transceivers (`TXOUTCLK`, `RXOUTCLK`, PCIe `ODIV2`) go through BUFG_GT, which can also
  divide. A BUFG_GT cannot drive another BUFG_GT (DRC REQP-1849, see
  [troubleshooting](troubleshooting.md#bufg_gt-i-pin-should-not-be-driven-by-another-bufg_gt-drc-reqp-1849)).
- **Gate clocks with BUFGCE**, never with LUTs. Each clock region has 24 global clock tracks (UG572), so
  keep the number of clocks in one region well below that.
- **Every clock crossing needs a constraint.** Use `set_clock_groups -asynchronous` between unrelated
  clocks (system clock vs SFP or PCIe reference), plus `set_max_delay -datapath_only` or `set_bus_skew` on
  multi-bit crossings. The library's [`bsp_cdc_gray_count`](../lib/rtl/bsp_cdc_gray_count.sv) and
  [`bsp_sync_bit`](../lib/rtl/bsp_sync_bit.sv) show the pattern.

## I/O banks on this board

| Bank | Type | VCCO | Clock region | What it can do | Used for |
|---|---|---|---|---|---|
| 64–66 | HP | – | X0Y0–X0Y2 | – | nothing known on this board |
| 67 | HP | 1.8 V | X0Y3 | LVDS in/out, bit slices (IDELAY/ODELAY, serdes), DCI | 100 MHz LVDS clock, `onewire` |
| 84 | HD | – | X1Y0 | – | nothing known on this board |
| 86, 87 | HD | 3.3 V | X1Y2, X1Y3 | single-ended LVCMOS, simple IDDR/ODDR, differential *inputs* only | LEDs, button, I2C, SFP sideband, PERST# |

HD banks have no bit slices, no IDELAY/ODELAY and no differential output buffer (checked in the device
model). Do not plan source-synchronous interfaces on them; they suit LEDs, I2C and other slow
sideband signals. Constrain them as asynchronous (`set_false_path`), as the BSP's XDC fragments do. All
unconnected pins are pulled up (`config.xdc`).

## Transceivers and hard blocks

- **SFP quad 227** wires only channels X0Y14 (SFP0) and X0Y15 (SFP1) to the cages; X0Y12 and X0Y13 are
  unconnected. Both cages can share QPLL0, as the BSP's examples do. To run the cages at **different rates**
  (one at 10G, one at 25G), put one on QPLL0 and the other on QPLL1: each GTYE4_COMMON has two QPLLs.
- **The 100G CMAC hard block** sits in clock region X3Y3 next to quad 227. It needs four lanes (CAUI-4),
  and only two reach the cages, so it is of no use on this board. Use soft MACs for 10G/25G, like
  [`examples/eth_sfp`](../examples/eth_sfp).
- **PCIe** is a single PCIE40E4 in X3Y0, with lanes on quads 224–225 in reversed order
  ([`examples/pcie_dma`](../examples/pcie_dma)). Its user clock is 250 MHz at Gen3 x8, so pipeline the user
  logic for that.
- **SYSMON** watches temperature and supplies, and every BSP bitstream enables over-temperature shutdown.
  The heatsink assumes server airflow; see [hardware.md](hardware.md#power-and-thermal).

## Checklist

- [ ] Reset only control state; synchronous, active-high; use initial values elsewhere.
- [ ] No asynchronous resets on registers you want inside DSP, block RAM or UltraRAM.
- [ ] Block RAM / UltraRAM reads: two register stages; DSP MACs: A/B, M and P stages.
- [ ] Spare pipeline stages for retiming marked `shreg_extract = "no"`; clock constraints read before
      `synth_design`; `-global_retiming on` where it helps.
- [ ] MMCMs from the 100 MHz clock in bank 67; transceiver clocks through BUFG_GT; clock gating with BUFGCE.
- [ ] Every clock crossing synchronised and constrained.
- [ ] HD banks only for slow 3.3 V signals.
- [ ] Memory budget within ~3.3 MiB on chip; no DRAM.
- [ ] `report_control_sets`, `report_methodology` and `report_timing_summary` clean before building a
      bitstream.
