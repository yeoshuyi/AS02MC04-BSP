# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for the blinky AXI4-Lite register block."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiLiteBus, AxiLiteMaster

ROOT = Path(__file__).resolve().parents[3]


async def setup(dut) -> AxiLiteMaster:
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.build_id.value = 0x12345678
    dut.freq_sfp.value = 156_250_000
    dut.freq_pcie.value = 0
    dut.freq_updates.value = 7
    dut.gpio_in.value = 0xA5
    dut.rst.value = 1
    axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)
    return axil


async def rd(axil: AxiLiteMaster, addr: int) -> int:
    return int.from_bytes((await axil.read(addr, 4)).data, "little")


@cocotb.test()
async def read_only_registers(dut):
    axil = await setup(dut)
    assert await rd(axil, 0x00) == 0x41533032
    assert await rd(axil, 0x04) == 0x00010000
    assert await rd(axil, 0x08) == 0x12345678
    assert await rd(axil, 0x1C) == 156_250_000
    assert await rd(axil, 0x20) == 0
    assert await rd(axil, 0x24) == 7
    assert await rd(axil, 0x28) == 0xA5
    assert await rd(axil, 0x80) == 0


@cocotb.test()
async def scratch_and_byte_strobes(dut):
    axil = await setup(dut)
    await axil.write(0x0C, (0xDEADBEEF).to_bytes(4, "little"))
    assert await rd(axil, 0x0C) == 0xDEADBEEF
    await axil.write(0x0D, b"\x55")  # byte lane 1 only
    assert await rd(axil, 0x0C) == 0xDEAD55EF


@cocotb.test()
async def led_control(dut):
    axil = await setup(dut)
    assert int(dut.led_override.value) == 0
    await axil.write(0x10, (0x8000_01FF).to_bytes(4, "little"))
    await ClockCycles(dut.clk, 1)
    assert int(dut.led_override.value) == 1
    assert int(dut.led_value.value) == 0x1FF


@cocotb.test()
async def uptime_is_coherent(dut):
    axil = await setup(dut)
    lo1 = await rd(axil, 0x14)
    hi1 = await rd(axil, 0x18)
    await ClockCycles(dut.clk, 100)
    lo2 = await rd(axil, 0x14)
    assert hi1 == 0 and lo2 > lo1 + 100


@cocotb.test()
async def writes_to_read_only_are_ignored(dut):
    axil = await setup(dut)
    await axil.write(0x00, (0).to_bytes(4, "little"))
    assert await rd(axil, 0x00) == 0x41533032


def test_blinky_regs() -> None:
    sys.path.insert(0, str(ROOT / "lib" / "tb"))
    from sim_runner import run
    run("blinky_regs", [ROOT / "examples/blinky/rtl/blinky_regs.sv"], "test_blinky_regs", Path(__file__).parent)
