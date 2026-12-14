<!-- SPDX-License-Identifier: MIT -->
# eth_sfp: 10GBASE-R and 25GBASE-R Ethernet on both SFP cages

A complete 10 Gb/s or 25 Gb/s Ethernet datapath in SystemVerilog: MAC, BASE-R PCS (64b/66b, scrambler,
gearbox, block lock), and a test-frame generator and checker. AMD's transceiver wizard is used only as a
raw PMA. Everything is controlled from Vivado over JTAG, with no PCIe host needed.

| Build | Line rate | Datapath | User clock | Transceiver PLL |
|---|---|---|---|---|
| `10g` | 10.3125 Gb/s | 64 bits | 161.13 MHz | QPLL0, integer |
| `25g` | 25.78125 Gb/s | 128 bits | 201.42 MHz | QPLL0, fractional-N (156.25 MHz × 165) |

One top level (`DATA_W` = 64 or 128) and one set of library modules cover both rates.

```
                       tx_clk (shared)                                  GTY quad 227
 bsp_eth_pkt_gen ─AXIS─▶ bsp_eth_mac_tx ─XGMII─▶ bsp_eth_pcs ─raw─▶ X0Y15 (SFP0)
 bsp_eth_pkt_check ◀─AXIS─ bsp_eth_mac_rx ◀─XGMII─ (per-port rx_clk) ◀─raw─ X0Y14 (SFP1)
                                    jtag_axi_0 ─AXI4-Lite─▶ eth_sfp_regs (100 MHz)
```

| Module | Role |
|---|---|
| [`bsp_eth_mac_pcs`](../../lib/rtl/bsp_eth_mac_pcs.sv) | MAC + PCS, AXI4-Stream ↔ raw transceiver data, 64-bit (10G) or 128-bit (25G). Reuse it in your own design |
| [`bsp_eth_mac_tx`](../../lib/rtl/bsp_eth_mac_tx.sv) / [`_rx`](../../lib/rtl/bsp_eth_mac_rx.sv) | preamble, padding, FCS, IFG; RX accepts a start on any 4-byte lane, back to back at the minimum gap |
| [`bsp_eth_pcs`](../../lib/rtl/bsp_eth_pcs.sv) | IEEE 802.3 clauses 49/107: `bsp_baser_*` encoder/decoder, scrambler, gearboxes, block lock |
| [`bsp_eth_pkt_gen`](../../lib/rtl/bsp_eth_pkt_gen.sv) / [`_check`](../../lib/rtl/bsp_eth_pkt_check.sv) | numbered broadcast frames (EtherType 0x88B5), content and sequence check |
| [`eth_sfp_ports`](rtl/eth_sfp_ports.sv) | both cages: transceivers, MAC + PCS, generator, checker and the register block. [`pcie_dma`](../pcie_dma) includes it too, with the registers in BAR 0 |
| [`eth_sfp_regs`](rtl/eth_sfp_regs.sv) | control and counters; the register map is in the file header |

Every library module has a cocotb testbench in [`lib/tb`](../../lib/tb). These include a serial loopback with
arbitrary bit offsets, and an independent Python clause-49 decoder of the transmitted bit stream.

## Build and test

```bash
make                            # -> build/10g/ and build/25g/as02mc04_eth_sfp.bit
make -C ../../tests eth10g      # near-end PMA loopback on both ports, 6 frame lengths + negative control
make -C ../../tests eth25g      # the same at 25GBASE-R
```

The hardware test needs no modules or cables. Each port loops its own transmitter back inside the
transceiver, and the test requires every generated frame to arrive intact (no bad or lost frames). As a
negative control it inverts the RX polarity and checks that no good frames arrive.

## Talking to a real NIC (Intel X520 / any 10GBASE-R port)

Use the `10g` build. For a 25G partner use the `25g` build and an SFP28 cable or optics; the partner must
have RS-FEC turned off (`ethtool --set-fec <if> encoding off`), because this example has no FEC.

Fit an SFP+ DAC cable, or two 10GBASE-SR/LR optics and fibre, between an SFP cage and the NIC. On the
host the NIC is a normal network interface; on our bench it is `ens16f0`/`ens16f1` (Intel 82599ES).

1. Load the design and turn off loopback: write `CTRL = 0x0` (`bsp::axi::write 0x10 {0x0}`), then
   check `STATUS[5:4]` (block lock). On the host, `ethtool ens16f0` should show `Link detected: yes`.
   If the lock bit stays low, try `CTRL[13:12]`/`[15:14]` (TX/RX polarity).
2. FPGA → host: enable the generator (`CTRL[0]` for SFP0), then run
   `sudo scripts/eth_frames.py recv ens16f0 --seconds 5`. It prints good, bad and lost frame counts.
   `sudo tcpdump -i ens16f0 -c 5 -xx ether proto 0x88b5` shows the raw frames.
3. Host → FPGA: `sudo scripts/eth_frames.py send ens16f0 --count 100000` and read `RX_OK`/`RX_BAD`
   (0x24/0x28). A Linux socket cannot send at line rate, but every frame must be counted good.

There is no IP stack in this example, so `ping` and `iperf` do not apply. The frame counters and
`eth_frames.py` cover the same ground at the Ethernet layer.

## Notes

- **Clocks.** The transmit side of both ports shares one user clock (161.13 or 201.42 MHz). Each receiver runs on its own
  recovered clock, so the two cages can face different link partners.
- **Throughput.** The transmit MAC starts every frame on the first lane of a word and does not use deficit
  idle count, so back-to-back minimum frames run a little below the theoretical line rate; large frames are
  within 1 %. The receive MAC accepts starts on any 4-byte lane at the minimum gap.
- **Not included.** There is no RS-FEC (not used at 10G, optional at 25G), auto-negotiation (10GBASE-R has none), pause frames or statistics
  beyond the frame counters.
