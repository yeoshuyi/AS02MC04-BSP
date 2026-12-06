<!-- SPDX-License-Identifier: MIT -->
# ibert_sfp: transceiver bit-error-ratio test on the SFP lanes

AMD's IBERT core on GTY quad 227, which carries both SFP28 cages. Use it to prove the transceivers, the
156.25 MHz reference clock and QPLL0 work, before you debug any Ethernet design.

| GTY channel | Site | Cage |
|---|---|---|
| 3 | X0Y15 | SFP0 (A4/A3 RX, B7/B6 TX) |
| 2 | X0Y14 | SFP1 (B2/B1 RX, D7/D6 TX) |
| 1, 0 | X0Y13, X0Y12 | not connected to a cage |

```bash
make                              # builds build/10.3125/ and build/25.0/ (two bitstreams)
make -C ../../tests ibert         # near-end PMA loopback, PRBS-31, >= 1e12 bits per lane per rate
```

The test runs entirely inside the chip, so no module or cable is needed. With modules or a DAC cable
fitted, open the bitstream in the Vivado Serial I/O Analyzer, set loopback to *None*, and run a
far-end or cable-loopback test.

**Result on our board** ([evidence](../../docs/evidence/m4_ibert.log)): 0 errors in about 1.0e12 bits on both
lanes at 10.3125 and 25.0 Gb/s (BER < 1e-12). QPLL0 locked, and injected errors were counted.

## Notes

- **25.0 vs 25.78125 Gb/s.** 25GBASE-R runs at 25.78125 Gb/s, which is 156.25 MHz × 165. The IBERT
  wizard only offers integer-N QPLL settings, so with the board's 156.25 MHz reference it accepts
  10.3125 Gb/s (×66) and 25.0 Gb/s (×160) but not 25.78125 Gb/s. 25.0 Gb/s exercises the same analogue
  path. The exact 25G Ethernet rate is covered by the 25G Ethernet example.
- **Timing.** The GT clocks and the 100 MHz system clock come from different oscillators. Without
  `set_clock_groups -asynchronous`, the IBERT core's internal clock-domain crossings fail timing by about 3 ns.
  See `ibert_sfp.xdc`.
