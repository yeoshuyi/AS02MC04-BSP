# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for the board management example's AXI4-Lite register block."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiLiteBus, AxiLiteMaster


async def setup(dut) -> AxiLiteMaster:
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
    dut.sfp_status.value = 0b100101
    dut.rst.value = 1
    await ClockCycles(dut.clk, 4)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)
    return axil


@cocotb.test(timeout_time=100, timeout_unit="us")
async def identity_and_status(dut):
    axil = await setup(dut)
    assert await axil.read_dword(0x00) == 0x41533032
    assert await axil.read_dword(0x08) == 0x4D474D54
    assert await axil.read_dword(0x14) == 0b100101
    assert await axil.read_dword(0x40) == 0, "unmapped registers read as zero"


@cocotb.test(timeout_time=100, timeout_unit="us")
async def scratch_and_leds(dut):
    axil = await setup(dut)
    await axil.write_dword(0x0C, 0xDEADBEEF)
    await axil.write(0x0C, b"\x11")
    assert await axil.read_dword(0x0C) == 0xDEADBE11, "byte strobes must be honoured"
    await axil.write_dword(0x10, 0xFFFF_FF2A)
    assert await axil.read_dword(0x10) == 0x2A
    assert int(dut.led.value) == 0x2A


def test_board_mgmt_regs() -> None:
    sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "lib" / "tb"))
    from sim_runner import run
    run("board_mgmt_regs", [Path(__file__).parents[1] / "rtl" / "board_mgmt_regs.sv"], "test_board_mgmt_regs",
        Path(__file__).parent)
