# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for scripts/pcie_dma_test.py with ordinary files standing in for the XDMA devices."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import pcie_dma_test as t


def make_card(tmp_path: Path, link_up: bool = True, corrupt: bool = False) -> t.Card:
    """BAR 0 image with the example's registers; one memory file shared by both DMA directions."""
    user = bytearray(0x2000)
    struct.pack_into("<I", user, t.REG_ID, t.ID)
    struct.pack_into("<I", user, t.REG_EXAMPLE, t.EXAMPLE)
    struct.pack_into("<I", user, t.REG_STATUS, int(link_up))
    struct.pack_into("<I", user, t.SYSMON + 0, int((40.0 + 280.23087870) * 65536 / 509.3140064))
    struct.pack_into("<I", user, t.SYSMON + 4, int(0.85 * 65536 / 3.0))
    (tmp_path / "x_user").write_bytes(bytes(user))
    (tmp_path / "x_h2c_0").write_bytes(bytes(t.MEMORY_BYTES))
    card = t.Card(tmp_path / "x_user", tmp_path / "x_h2c_0", tmp_path / ("x_h2c_0" if not corrupt else "x_c2h_0"))
    if corrupt:
        (tmp_path / "x_c2h_0").write_bytes(b"\x01" * t.MEMORY_BYTES)
    return card


def test_device_names() -> None:
    card = t.Card.from_name("xdma1", Path("/dev"))
    assert (card.user, card.h2c, card.c2h) == (Path("/dev/xdma1_user"), Path("/dev/xdma1_h2c_0"),
                                                Path("/dev/xdma1_c2h_0"))


def test_sysmon_conversions() -> None:
    assert abs(t.sysmon_temperature(0x9C00) - 30.5) < 0.5
    assert abs(t.sysmon_supply(0x4888) - 0.85) < 0.001


def test_dma_cases_stay_inside_memory() -> None:
    import random
    for addr, length in t.dma_cases(random.Random(3)):
        assert length > 0 and 0 <= addr and addr + length <= t.MEMORY_BYTES


def test_healthy_card_passes(tmp_path: Path) -> None:
    assert t.run(make_card(tmp_path), seed=1) == []


def test_link_down_and_bad_memory_fail(tmp_path: Path) -> None:
    failures = t.run(make_card(tmp_path, link_up=False, corrupt=True), seed=1)
    assert "link up" in failures
    assert any(f.startswith("DMA") for f in failures)
