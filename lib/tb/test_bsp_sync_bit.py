# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_sync_bit."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer


@cocotb.test()
async def output_starts_at_init_and_follows_after_stages(dut):
    stages, init = int(dut.STAGES.value), int(dut.INIT.value)
    dut.d.value = init
    await Timer(1, unit="ns")
    assert int(dut.q.value) == init, "q must hold INIT out of configuration"
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await ClockCycles(dut.clk, 2)

    for value in (1 - init, init, 1 - init):
        await FallingEdge(dut.clk)
        dut.d.value = value
        await ClockCycles(dut.clk, stages - 1)
        await FallingEdge(dut.clk)
        assert int(dut.q.value) != value, f"q changed before {stages} edges"
        await ClockCycles(dut.clk, 1)
        await FallingEdge(dut.clk)
        assert int(dut.q.value) == value, f"q did not follow d after {stages} edges"


@pytest.mark.parametrize(("stages", "init"), [(2, 0), (3, 1)])
def test_bsp_sync_bit(stages: int, init: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_sync_bit", [ROOT / "lib/rtl/bsp_sync_bit.sv"], "test_bsp_sync_bit", Path(__file__).parent,
        {"STAGES": stages, "INIT": init})
