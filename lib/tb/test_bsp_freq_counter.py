# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_freq_counter."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

GATE = 1000          # ref_clk cycles per gate in simulation
REF_NS = 10.0        # 100 MHz reference


async def setup(dut, meas_ns: float | None) -> None:
    cocotb.start_soon(Clock(dut.ref_clk, REF_NS, unit="ns").start())
    if meas_ns is not None:
        cocotb.start_soon(Clock(dut.meas_clk, meas_ns, unit="ns").start())
    else:
        dut.meas_clk.value = 0
    dut.ref_rst.value = 1
    await ClockCycles(dut.ref_clk, 5)
    dut.ref_rst.value = 0


async def wait_updates(dut, n: int) -> None:
    while int(dut.updates.value) < n:
        await RisingEdge(dut.ref_clk)
    await RisingEdge(dut.ref_clk)


@cocotb.test()
async def measures_156m25_against_100m(dut):
    await setup(dut, 6.4)
    await wait_updates(dut, 2)
    expected = GATE * REF_NS / 6.4  # 1562.5
    assert abs(int(dut.count.value) - expected) <= 1, int(dut.count.value)


@cocotb.test()
async def first_gate_only_primes(dut):
    await setup(dut, 10.0)
    await ClockCycles(dut.ref_clk, GATE + 10)
    assert int(dut.updates.value) == 0
    assert int(dut.count.value) == 0
    await wait_updates(dut, 1)
    assert abs(int(dut.count.value) - GATE) <= 1


@cocotb.test()
async def stopped_clock_reads_zero(dut):
    await setup(dut, None)
    await wait_updates(dut, 2)
    assert int(dut.count.value) == 0


def test_bsp_freq_counter() -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_freq_counter", [ROOT / "lib/rtl/bsp_freq_counter.sv"], "test_bsp_freq_counter",
        Path(__file__).parent, {"GATE_CYCLES": GATE})
