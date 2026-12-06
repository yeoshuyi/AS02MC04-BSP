# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_pkt_check."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiStreamBus, AxiStreamFrame, AxiStreamSource

sys.path.insert(0, str(Path(__file__).parent))
from eth_test_frames import make_frame


async def setup(dut) -> AxiStreamSource:
    cocotb.start_soon(Clock(dut.clk, 6.4, unit="ns").start())
    source = AxiStreamSource(AxiStreamBus.from_prefix(dut, "s_axis"), dut.clk, dut.rst)
    dut.rst.value = 1
    await ClockCycles(dut.clk, 4)
    dut.rst.value = 0
    return source


async def counters(dut, source: AxiStreamSource) -> tuple[int, int, int]:
    await source.wait()
    await ClockCycles(dut.clk, 3)
    return int(dut.frames_ok.value), int(dut.frames_bad.value), int(dut.seq_errors.value)


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def good_frames_in_sequence(dut):
    source = await setup(dut)
    for seq, length in enumerate([60, 61, 67, 64, 1514, 9000]):
        await source.send(AxiStreamFrame(make_frame(seq + 100, length)))
    assert await counters(dut, source) == (6, 0, 0)


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def corrupt_and_flagged_frames_are_bad(dut):
    source = await setup(dut)
    for byte in (0, 13, 20, 59):          # destination, EtherType, sequence, last payload byte
        frame = bytearray(make_frame(1, 60))
        frame[byte] ^= 0x40
        await source.send(AxiStreamFrame(frame))
    await source.send(AxiStreamFrame(make_frame(2, 60), tuser=1))
    await source.send(AxiStreamFrame(make_frame(3, 12)))   # too short to hold a sequence number
    frame = bytearray(make_frame(4, 60))
    frame[6] ^= 0xFF                      # the source MAC is not checked
    await source.send(AxiStreamFrame(frame))
    assert await counters(dut, source) == (1, 6, 0)


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def sequence_gaps_are_counted(dut):
    source = await setup(dut)
    for seq in (5, 6, 8, 9, 9, 10):       # one lost frame, one repeated frame
        await source.send(AxiStreamFrame(make_frame(seq, 64)))
    assert await counters(dut, source) == (6, 0, 2)


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_pkt_check(data_w: int) -> None:
    from sim_runner import ROOT, run
    run("bsp_eth_pkt_check", [ROOT / "lib/rtl/bsp_eth_pkt_check.sv"], "test_bsp_eth_pkt_check",
        Path(__file__).parent, {"DATA_W": data_w})
