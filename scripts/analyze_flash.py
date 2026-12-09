#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""List the UltraScale+ bitstreams inside a raw QSPI flash dump.

For each sync word (0xAA995566) it reports the offset, the IDCODE written to the device,
WBSTAR and IPROG commands (MultiBoot), and where the image appears to end.
"""
from __future__ import annotations

import argparse
import hashlib
import struct
import sys
from pathlib import Path

SYNC = bytes.fromhex("AA995566")
REG_NAMES = {0x0C: "IDCODE", 0x10: "WBSTAR", 0x04: "CMD", 0x11: "TIMER", 0x0B: "COR0", 0x0E: "COR1"}
CMD_NAMES = {0x0F: "IPROG", 0x0D: "DESYNC", 0x07: "RCRC", 0x05: "START", 0x00: "NULL", 0x01: "WCFG"}


def parse_packets(data: bytes, start: int, limit: int = 4096) -> list[str]:
    """Decode the first type-1 register writes after a sync word (stops at the first FDRI burst)."""
    notes = []
    pos = start
    end = min(len(data) - 4, start + limit * 4)
    while pos < end:
        (word,) = struct.unpack(">I", data[pos:pos + 4])
        pos += 4
        header_type = word >> 29
        if header_type == 1:
            op = (word >> 27) & 0x3
            reg = (word >> 13) & 0x3FFF
            count = word & 0x7FF
            if pos + 4 * count > len(data):  # cut off mid-packet: a truncated dump
                break
            if op == 2 and count and reg in REG_NAMES:
                (value,) = struct.unpack(">I", data[pos:pos + 4])
                name = REG_NAMES[reg]
                if name == "CMD":
                    notes.append(f"CMD {CMD_NAMES.get(value, hex(value))}")
                else:
                    notes.append(f"{name}=0x{value:08X}")
            if reg == 0x02 and op == 2 and count == 0:  # FDRI followed by a type-2 packet
                break
            pos += 4 * count
        elif header_type == 2:
            break
    return notes


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dump", type=Path)
    args = parser.parse_args()
    data = args.dump.read_bytes()
    print(f"file      {args.dump.name}  {len(data)} bytes  sha256 {hashlib.sha256(data).hexdigest()}")
    used = len(data) - data.count(b"\xff")
    print(f"non-0xFF  {used} bytes ({100 * used / max(len(data), 1):.1f} %)")
    offsets = []
    pos = data.find(SYNC)
    while pos != -1:
        offsets.append(pos)
        pos = data.find(SYNC, pos + 4)
    images = []
    for off in offsets:
        notes = parse_packets(data, off + 4)
        if any(n.startswith("IDCODE") for n in notes):
            images.append((off, notes))
    for i, (off, notes) in enumerate(images):
        nxt = images[i + 1][0] if i + 1 < len(images) else len(data)
        tail = data[off:nxt].rstrip(b"\xff")
        print(f"image {i}   sync @ 0x{off:08X}  ~{len(tail) / 1e6:.2f} MB  {' '.join(dict.fromkeys(notes))}")
    if not images:
        print("no bitstream found (blank or unknown format)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
