#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Combine three or more flash readbacks into one backup by per-byte majority vote.

JTAG readback of the AS02MC04 flash can return short corrupted bursts (docs/troubleshooting.md).
Every byte of the output must be agreed by a strict majority of the inputs, otherwise nothing is written.
"""
from __future__ import annotations

import argparse
import hashlib
import sys
from collections import Counter
from pathlib import Path

CHUNK = 4096


def vote(images: list[bytes]) -> tuple[bytes, list[int], int]:
    """Return (voted image, per-input count of minority bytes, bytes without a majority)."""
    need = len(images) // 2 + 1
    out = bytearray(images[0])
    minority = [0] * len(images)
    undecided = 0
    for start in range(0, len(out), CHUNK):
        chunks = [img[start:start + CHUNK] for img in images]
        if all(c == chunks[0] for c in chunks[1:]):
            continue
        for i in range(len(chunks[0])):
            column = [c[i] for c in chunks]
            value, count = Counter(column).most_common(1)[0]
            if count < need:
                undecided += 1
                continue
            out[start + i] = value
            for k, byte in enumerate(column):
                minority[k] += byte != value
    return bytes(out), minority, undecided


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("inputs", type=Path, nargs="+")
    args = parser.parse_args()
    if len(args.inputs) < 3:
        parser.error("need at least three readbacks")
    images = [p.read_bytes() for p in args.inputs]
    if len({len(i) for i in images}) != 1:
        parser.error("inputs differ in size")
    voted, minority, undecided = vote(images)
    for path, bad in zip(args.inputs, minority):
        print(f"{path.name}: {bad} byte(s) outvoted")
    if undecided:
        print(f"FAIL: {undecided} byte(s) have no majority; take more readbacks")
        return 1
    args.output.write_bytes(voted)
    print(f"PASS: wrote {args.output} sha256 {hashlib.sha256(voted).hexdigest()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
