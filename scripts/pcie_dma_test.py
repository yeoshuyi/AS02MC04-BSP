#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Host-side test of examples/pcie_dma through AMD's XDMA Linux driver (dma_ip_drivers).

With the card in a slot, the bitstream loaded and the driver installed (see the example README):

    sudo scripts/pcie_dma_test.py                    # identity, link, SYSMON, DMA round trips
    sudo scripts/pcie_dma_test.py --device xdma1     # a second card

The driver exposes BAR 0 (AXI4-Lite) as /dev/<dev>_user and the DMA channels as /dev/<dev>_h2c_0
(host to card) and /dev/<dev>_c2h_0 (card to host); a file offset is a card AXI address.
Exit 0 = PASS, 1 = FAIL, 2 = setup problem.
"""
from __future__ import annotations

import argparse
import os
import random
import struct
import sys
import time
from dataclasses import dataclass
from pathlib import Path

ID = 0x41533032          # "AS02"
EXAMPLE = 0x50444D41     # "PDMA"
REG_ID, REG_EXAMPLE, REG_SCRATCH, REG_STATUS, REG_CYCLES = 0x00, 0x08, 0x0C, 0x14, 0x18
SYSMON = 0x1000          # SYSMONE4 DRP registers, 4 bytes per register
MEMORY_BYTES = 512 * 1024


@dataclass
class Card:
    user: Path
    h2c: Path
    c2h: Path

    @classmethod
    def from_name(cls, name: str, dev: Path = Path("/dev")) -> Card:
        return cls(dev / f"{name}_user", dev / f"{name}_h2c_0", dev / f"{name}_c2h_0")

    def missing(self) -> list[Path]:
        return [p for p in (self.user, self.h2c, self.c2h) if not p.exists()]

    def read32(self, addr: int) -> int:
        with open(self.user, "rb", buffering=0) as f:
            return struct.unpack("<I", os.pread(f.fileno(), 4, addr))[0]

    def write32(self, addr: int, value: int) -> None:
        with open(self.user, "r+b", buffering=0) as f:
            os.pwrite(f.fileno(), struct.pack("<I", value), addr)

    def dma_write(self, addr: int, data: bytes) -> None:
        with open(self.h2c, "r+b", buffering=0) as f:
            if os.pwrite(f.fileno(), data, addr) != len(data):
                raise OSError("short DMA write")

    def dma_read(self, addr: int, length: int) -> bytes:
        with open(self.c2h, "rb", buffering=0) as f:
            return os.pread(f.fileno(), length, addr)


def sysmon_temperature(code: int) -> float:
    """SYSMONE4 temperature transfer function with the on-chip reference (UG580)."""
    return (code & 0xFFFF) * 509.3140064 / 65536.0 - 280.23087870


def sysmon_supply(code: int) -> float:
    """SYSMONE4 supply channels, 3 V full scale (UG580)."""
    return (code & 0xFFFF) * 3.0 / 65536.0


def dma_cases(rng: random.Random) -> list[tuple[int, int]]:
    """(card address, length) pairs: the whole memory, then unaligned and boundary-crossing transfers."""
    cases = [(0, MEMORY_BYTES), (1, 31), (4095, 2), (MEMORY_BYTES - 64, 64)]
    for _ in range(20):
        length = rng.randint(1, 64 * 1024)
        cases.append((rng.randrange(MEMORY_BYTES - length), length))
    return cases


def run(card: Card, seed: int) -> list[str]:
    """Runs every check; returns the failures (empty = pass)."""
    failures: list[str] = []

    def check(name: str, ok: bool, detail: str = "") -> None:
        print(f"INFO: {name:<40} {'ok' if ok else 'FAIL'}  {detail}")
        if not ok:
            failures.append(name)

    check("register block identity", card.read32(REG_ID) == ID and card.read32(REG_EXAMPLE) == EXAMPLE)
    card.write32(REG_SCRATCH, 0x5A5A1234)
    check("scratch register", card.read32(REG_SCRATCH) == 0x5A5A1234)
    status = card.read32(REG_STATUS)
    check("link up", bool(status & 1), f"STATUS=0x{status:08x}")

    temp = sysmon_temperature(card.read32(SYSMON + 4 * 0x00))
    vccint = sysmon_supply(card.read32(SYSMON + 4 * 0x01))
    check("SYSMON temperature", 0.0 < temp < 85.0, f"{temp:.1f} C")
    check("SYSMON VCCINT", 0.825 <= vccint <= 0.876, f"{vccint:.3f} V")

    rng = random.Random(seed)
    for addr, length in dma_cases(rng):
        data = rng.randbytes(length)
        t0 = time.perf_counter()
        card.dma_write(addr, data)
        t1 = time.perf_counter()
        back = card.dma_read(addr, length)
        t2 = time.perf_counter()
        if back != data:
            check(f"DMA {length} bytes at 0x{addr:x}", False, "read-back differs")
        elif length == MEMORY_BYTES:
            check(f"DMA whole memory ({length // 1024} KiB)", True,
                  f"H2C {length / (t1 - t0) / 1e6:.0f} MB/s, C2H {length / (t2 - t1) / 1e6:.0f} MB/s")
    if not any(f.startswith("DMA") for f in failures):
        check("DMA unaligned and random transfers", True, f"{len(dma_cases(random.Random(seed))) - 1} transfers")
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--device", default="xdma0", help="driver device name prefix (default xdma0)")
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    card = Card.from_name(args.device)
    if missing := card.missing():
        print(f"ERROR: {', '.join(map(str, missing))} not found; load the xdma driver (see examples/pcie_dma)")
        return 2
    failures = run(card, args.seed)
    for f in failures:
        print(f"FAIL: {f}")
    print("PASS: pcie_dma" if not failures else "")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
