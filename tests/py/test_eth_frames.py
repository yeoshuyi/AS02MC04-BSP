# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for scripts/eth_frames.py against the testbench model of bsp_eth_pkt_gen."""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "lib" / "tb"))

import eth_frames
from eth_test_frames import make_frame

SRC = bytes.fromhex("020000000001")


@pytest.mark.parametrize("length", [60, 61, 67, 1514, 9000])
def test_frames_match_the_rtl_model(length: int) -> None:
    assert eth_frames.build_frame(7, length, SRC) == make_frame(7, length)


def test_parse_accepts_good_and_rejects_corrupt_frames() -> None:
    frame = eth_frames.build_frame(0x1234, 100, SRC)
    assert eth_frames.parse_frame(frame) == 0x1234
    for byte in (0, 12, 20, 99):
        bad = bytearray(frame)
        bad[byte] ^= 1
        assert eth_frames.parse_frame(bytes(bad)) is None


def test_stats_count_lost_frames() -> None:
    stats = eth_frames.Stats()
    for seq in (1, 2, 5, 6):
        stats.add(eth_frames.build_frame(seq, 64, SRC))
    stats.add(b"\x00" * 64)
    assert (stats.good, stats.bad, stats.lost) == (4, 1, 2)


def test_length_limits() -> None:
    with pytest.raises(ValueError):
        eth_frames.build_frame(0, 59, SRC)
