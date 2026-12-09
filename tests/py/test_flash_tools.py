# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Unit tests for scripts/flash_vote.py and scripts/analyze_flash.py."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))

import analyze_flash
import flash_vote


def test_vote_repairs_one_corrupt_burst_per_read() -> None:
    good = bytes(range(256)) * 64
    a = bytearray(good); a[100:120] = b"\x00" * 20
    b = bytearray(good); b[9000:9010] = b"\xff" * 10
    voted, minority, undecided = flash_vote.vote([bytes(a), bytes(b), good])
    assert voted == good
    assert minority == [20, 10, 0]
    assert undecided == 0


def test_vote_reports_bytes_without_majority() -> None:
    _, _, undecided = flash_vote.vote([b"\x01\x02", b"\x03\x02", b"\x04\x02"])
    assert undecided == 1


def type1_write(reg: int, value: int) -> bytes:
    return struct.pack(">II", (1 << 29) | (2 << 27) | (reg << 13) | 1, value)


def test_parse_packets_finds_idcode_wbstar_and_iprog() -> None:
    body = type1_write(0x10, 0x00400000) + type1_write(0x0C, 0x04A63093) + type1_write(0x04, 0x0F)
    notes = analyze_flash.parse_packets(b"\xff" * 4 + analyze_flash.SYNC + body, 8)
    assert notes == ["WBSTAR=0x00400000", "IDCODE=0x04A63093", "CMD IPROG"]


def test_parse_packets_stops_at_a_truncated_dump() -> None:
    """A register write cut off before its value (a partial readback) used to raise struct.error."""
    data = analyze_flash.SYNC + type1_write(0x0C, 0x04A63093)[:6]
    assert analyze_flash.parse_packets(data, 4) == []


def test_analyze_empty_dump(tmp_path: Path, monkeypatch, capsys) -> None:
    """An empty file used to divide by zero."""
    dump = tmp_path / "empty.bin"
    dump.write_bytes(b"")
    monkeypatch.setattr(sys, "argv", ["analyze_flash.py", str(dump)])
    assert analyze_flash.main() == 0
    assert "no bitstream found" in capsys.readouterr().out
