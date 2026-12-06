# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Python model of the bsp_eth_pkt_gen test-frame format."""
from __future__ import annotations

import struct

ETHERTYPE = 0x88B5


def make_frame(seq: int, length: int, src_mac: int = 0x02_00_00_00_00_01) -> bytes:
    """Frame of `length` bytes (FCS excluded) as sent by bsp_eth_pkt_gen."""
    data = bytearray(b"\xff" * 6 + src_mac.to_bytes(6, "big") + struct.pack(">H", ETHERTYPE) + b"\x00\x00")
    word = 2
    while len(data) < length:
        data += struct.pack("<II", word, seq & 0xFFFFFFFF)
        word += 1
    return bytes(data[:length])
