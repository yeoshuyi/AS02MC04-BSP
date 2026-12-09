# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests of the as02dma command-line tool against the mock card (build it first: make -C sw/as02dma)."""
from __future__ import annotations

import subprocess
from pathlib import Path

import pytest

TOOL = Path(__file__).resolve().parents[1] / "as02dma" / "build" / "as02dma"
MEMORY_BYTES = 512 * 1024


def as02dma(*args: str) -> subprocess.CompletedProcess[str]:
    if not TOOL.exists():
        pytest.fail(f"{TOOL} not built; run make -C sw/as02dma")
    return subprocess.run([str(TOOL), "--mock", *args], capture_output=True, text=True, check=False)


def test_read_prints_the_register() -> None:
    result = as02dma("read", "0x0")
    assert result.returncode == 0 and result.stdout.strip() == "0x41533032"


@pytest.mark.parametrize("args", [("read", "0x100000000"), ("write", "0x10000000c", "1"),
                                  ("write", "0xc", "0x100000000")])
def test_values_wider_than_32_bits_are_refused(args: tuple[str, ...]) -> None:
    """They used to be truncated, so `read 0x100000000` read the ID register at 0."""
    result = as02dma(*args)
    assert result.returncode != 0, result.stdout


def test_h2c_refuses_a_file_larger_than_card_memory(tmp_path: Path) -> None:
    image = tmp_path / "big.bin"
    image.write_bytes(bytes(MEMORY_BYTES + 1))
    result = as02dma("h2c", "0", str(image))
    assert result.returncode != 0 and "wrote" not in result.stderr


def test_h2c_writes_a_whole_file(tmp_path: Path) -> None:
    image = tmp_path / "small.bin"
    image.write_bytes(bytes(range(256)) * 4)
    result = as02dma("h2c", "0x100", str(image))
    assert result.returncode == 0 and "wrote 1024 bytes at 0x100" in result.stderr
