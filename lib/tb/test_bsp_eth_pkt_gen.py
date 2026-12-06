# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_pkt_gen."""
from __future__ import annotations

import itertools
import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiStreamBus, AxiStreamSink

sys.path.insert(0, str(Path(__file__).parent))
from eth_test_frames import make_frame


async def setup(dut) -> AxiStreamSink:
    cocotb.start_soon(Clock(dut.clk, 6.4, unit="ns").start())
    sink = AxiStreamSink(AxiStreamBus.from_prefix(dut, "m_axis"), dut.clk, dut.rst)
    dut.enable.value = 0
    dut.frame_len.value = 60
    dut.rst.value = 1
    await ClockCycles(dut.clk, 4)
    dut.rst.value = 0
    return sink


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def frames_match_model(dut):
    sink = await setup(dut)
    rng = random.Random(1)
    sink.set_pause_generator(itertools.cycle([0, 0, 1, 0, 1, 1, 0]))
    for seq, length in enumerate([60, 61, 63, 64, 65, 71, 72, 1514]):
        dut.frame_len.value = length
        dut.enable.value = 1
        frame = await sink.recv()
        dut.enable.value = 0
        assert bytes(frame.tdata) == make_frame(seq, length), f"frame {seq} ({length} bytes) differs"
        await ClockCycles(dut.clk, rng.randint(0, 3))
    assert int(dut.frame_count.value) == 8


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def length_is_clamped(dut):
    sink = await setup(dut)
    dut.frame_len.value = 10
    dut.enable.value = 1
    assert len((await sink.recv()).tdata) == 60
    dut.frame_len.value = 16000
    while True:
        frame = await sink.recv()
        if len(frame.tdata) != 60:
            break
    dut.enable.value = 0
    assert len(frame.tdata) == 9000


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_pkt_gen(data_w: int) -> None:
    from sim_runner import ROOT, run
    run("bsp_eth_pkt_gen", [ROOT / "lib/rtl/bsp_eth_pkt_gen.sv"], "test_bsp_eth_pkt_gen", Path(__file__).parent,
        {"DATA_W": data_w})
