# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for the Python binding of libas02dma, against the mock card."""
from __future__ import annotations

import errno
import os
import subprocess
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


def test_closed_card_raises_instead_of_crashing() -> None:
    """A closed handle used to reach the C library as NULL and crash the interpreter."""
    code = ("import sys; sys.path.insert(0, sys.argv[1]); from as02dma import As02Error, Card\n"
            "card = Card.open(mock=True); card.close(); card.close()\n"
            "for call in (lambda: card.read32(0), lambda: card.dma_read(0, 4), lambda: card.name):\n"
            "    try:\n        call()\n    except As02Error:\n        continue\n    sys.exit(3)\n")
    binding = Path(__file__).resolve().parents[1] / "as02dma" / "python"
    result = subprocess.run([sys.executable, "-c", code, str(binding)], capture_output=True, check=False)
    assert result.returncode == 0, result


@pytest.mark.parametrize("addr", [-4, 1 << 32, (1 << 32) + Card.REG_SCRATCH])
def test_register_address_outside_32_bits_raises(card: Card, addr: int) -> None:
    """ctypes truncates to 32 bits, so these used to reach registers at small addresses."""
    with pytest.raises(As02Error):
        card.read32(addr)
    with pytest.raises(As02Error):
        card.write32(addr, 0)


def test_engine_registers(card: Card) -> None:
    assert card.read_engine32(0x0000) == 0x1FC00006   # H2C channel identifier (real card value)
    assert card.read_engine32(0x3008) == 1            # max payload 256 B


def test_read_to_clear_engine_register_is_refused(card: Card) -> None:
    with pytest.raises(As02Error) as e:
        card.read_engine32(0x0044)
    assert e.value.errno == errno.EPERM
