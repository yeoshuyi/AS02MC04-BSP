# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_cdc_gray_count: a counter crossing between unrelated clocks."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

WIDTH = 8   # small, so the tests cross the wrap-around many times


async def count_up(dut, cycles: int, seed: int) -> None:
    rng = random.Random(seed)
    value = 0
    for _ in range(cycles):
        await RisingEdge(dut.src_clk)
        if rng.random() < 0.7:
            value = (value + 1) % (1 << WIDTH)
        dut.src_count.value = value


async def check_destination(dut, cycles: int) -> int:
    """Every dst_clk sample must move forward by a small step (mod 2^WIDTH); returns the largest step."""
    last = int(dut.dst_count.value)
    largest = 0
    for _ in range(cycles):
        await RisingEdge(dut.dst_clk)
        now = int(dut.dst_count.value)
        step = (now - last) % (1 << WIDTH)
        assert step <= 4, f"dst_count jumped from {last} to {now}"
        largest = max(largest, step)
        last = now
    return largest


async def run_case(dut, src_ns: float, dst_ns: float) -> None:
    dut.src_count.value = 0
    cocotb.start_soon(Clock(dut.src_clk, src_ns, unit="ns").start())
    cocotb.start_soon(Clock(dut.dst_clk, dst_ns, unit="ns").start())
    await ClockCycles(dut.dst_clk, 8)
    writer = cocotb.start_soon(count_up(dut, 3000, seed=int(src_ns * 10)))
    await check_destination(dut, int(3000 * src_ns / dst_ns))
    await writer
    await ClockCycles(dut.dst_clk, 6)
    assert int(dut.dst_count.value) == int(dut.src_count.value), "dst_count must settle on the final value"


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def slow_to_fast(dut):
    await run_case(dut, src_ns=10.0, dst_ns=4.96)


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def fast_to_slow(dut):
    """A slower destination sees steps of more than one, but never a wrong value."""
    await run_case(dut, src_ns=6.2, dst_ns=10.0)


def test_bsp_cdc_gray_count() -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_cdc_gray_count", [ROOT / "lib/rtl/bsp_cdc_gray_count.sv"], "test_bsp_cdc_gray_count",
        Path(__file__).parent, {"WIDTH": WIDTH})
