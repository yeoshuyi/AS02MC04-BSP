# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Build XGMII-style word streams with frames at chosen lane offsets, for MAC receive tests."""
from __future__ import annotations

import struct
import zlib

IDLE, START, TERM, ERROR = 0x07, 0xFB, 0xFD, 0xFE
PREAMBLE = bytes([0x55] * 6 + [0xD5])


def frame_bytes(payload: bytes, fcs_ok: bool = True) -> list[tuple[int, int]]:
    """(byte, is_ctrl) pairs for start, preamble, payload, FCS and terminate."""
    fcs = zlib.crc32(payload) ^ (0 if fcs_ok else 1)
    body = PREAMBLE + payload + struct.pack("<I", fcs)
    return [(START, 1)] + [(b, 0) for b in body] + [(TERM, 1)]


class StreamBuilder:
    """Lays frames into a lane stream: starts on 4-byte boundaries, gaps of at least `min_gap` bytes."""

    def __init__(self, lanes: int) -> None:
        self.lanes = lanes
        self.chars: list[tuple[int, int]] = []

    def idle(self, n: int) -> None:
        self.chars += [(IDLE, 1)] * n

    def add(self, chars: list[tuple[int, int]], gap: int) -> None:
        """Append a frame after at least `gap` idle bytes (terminate included), start 4-byte aligned."""
        self.idle(max(gap - 1, 0))
        while len(self.chars) % 4:
            self.chars.append((IDLE, 1))
        self.chars += chars

    def words(self) -> list[tuple[int, int]]:
        """(data, ctrl) words, padded with idles to whole words plus a few idle words at the end."""
        chars = self.chars + [(IDLE, 1)] * (4 * self.lanes)
        while len(chars) % self.lanes:
            chars.append((IDLE, 1))
        out = []
        for w in range(0, len(chars), self.lanes):
            data = ctrl = 0
            for i, (b, c) in enumerate(chars[w:w + self.lanes]):
                data |= b << (8 * i)
                ctrl |= c << i
            out.append((data, ctrl))
        return out
