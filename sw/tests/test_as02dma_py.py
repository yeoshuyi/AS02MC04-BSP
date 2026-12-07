# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for the Python binding of libas02dma, against the mock card."""
from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "as02dma" / "python"))

from as02dma import As02Error, Card


@pytest.fixture
def card():
    with Card.open(mock=True) as c:
        yield c


def test_registers_and_sysmon(card: Card) -> None:
    assert card.name == "mock"
    assert card.identity_ok()
    assert card.read32(Card.REG_ID) == Card.ID
    card.write32(Card.REG_SCRATCH, 0xDEADBEEF)
    assert card.read32(Card.REG_SCRATCH) == 0xDEADBEEF
    s = card.sysmon()
    assert 39.9 < s.temperature_c < 40.1 and 0.84 < s.vccint_v < 0.86


def test_dma_round_trip(card: Card) -> None:
    data = os.urandom(Card.MEMORY_BYTES)
    card.dma_write(0, data)
    assert card.dma_read(0, len(data)) == data
    card.dma_write(12345, b"xyz")
    assert card.dma_read(12344, 5) == data[12344:12345] + b"xyz" + data[12348:12349]


def test_errors_raise(card: Card) -> None:
    with pytest.raises(As02Error):
        card.read32(2)
    with pytest.raises(As02Error):
        card.dma_read(Card.MEMORY_BYTES, 1)


def test_vfio_without_card_reports_cleanly() -> None:
    with pytest.raises(As02Error):
        Card.open("0000:ff:1f.7")
