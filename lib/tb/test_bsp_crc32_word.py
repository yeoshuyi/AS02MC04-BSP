# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_crc32_word against zlib's CRC-32, 64- and 128-bit words."""
from __future__ import annotations

import random
import sys
import zlib
from pathlib import Path

import cocotb
import pytest
from cocotb.triggers import Timer


@cocotb.test()
async def matches_zlib(dut):
    width = len(dut.data) // 8
    rng = random.Random(1)
    for _ in range(500):
        message = bytes(rng.getrandbits(8) for _ in range(width * rng.randint(1, 4)))
        crc = 0xFFFFFFFF
        for w in range(0, len(message), width):
            dut.crc_in.value = crc
            dut.data.value = int.from_bytes(message[w:w + width], "little")
            await Timer(1, unit="ns")
            crc = int(dut.crc_out.value)
        assert crc ^ 0xFFFFFFFF == zlib.crc32(message)


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_crc32_word(data_w: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_crc32_word", [ROOT / "lib/rtl/bsp_crc32_word.sv"], "test_bsp_crc32_word", Path(__file__).parent,
        {"DATA_W": data_w})
