# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for the PCIe DMA example's AXI4-Lite register block."""
from __future__ import annotations

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiLiteBus, AxiLiteMaster


async def setup(dut) -> AxiLiteMaster:
    cocotb.start_soon(Clock(dut.clk, 4, unit="ns").start())
    axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
    dut.status.value = 0b01
    dut.rst.value = 1
    await ClockCycles(dut.clk, 4)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)
    return axil


@cocotb.test(timeout_time=100, timeout_unit="us")
async def identity_status_and_cycles(dut):
    axil = await setup(dut)
    assert await axil.read_dword(0x00) == 0x41533032
    assert await axil.read_dword(0x08) == 0x50444D41
    assert await axil.read_dword(0x14) == 0b01
    first = await axil.read_dword(0x18)
    await ClockCycles(dut.clk, 100)
    assert 100 <= (await axil.read_dword(0x18)) - first < 200, "the cycle counter runs at the AXI clock"


@cocotb.test(timeout_time=100, timeout_unit="us")
async def scratch_and_leds(dut):
    axil = await setup(dut)
    await axil.write_dword(0x0C, 0x01234567)
    assert await axil.read_dword(0x0C) == 0x01234567
    await axil.write_dword(0x10, 0xFF)
    assert await axil.read_dword(0x10) == 0xF
    assert int(dut.led.value) == 0xF


def test_pcie_dma_regs() -> None:
    sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "lib" / "tb"))
    from sim_runner import run
    run("pcie_dma_regs", [Path(__file__).parents[1] / "rtl" / "pcie_dma_regs.sv"], "test_pcie_dma_regs",
        Path(__file__).parent)
