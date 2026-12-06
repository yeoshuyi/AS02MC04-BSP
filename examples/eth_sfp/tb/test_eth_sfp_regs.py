# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for the SFP Ethernet example AXI4-Lite register block."""
from __future__ import annotations

from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiLiteBus, AxiLiteMaster

ROOT = Path(__file__).resolve().parents[3]


async def setup(dut) -> AxiLiteMaster:
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.status.value = 0x0003_0033
    for p in range(2):
        dut.tx_frames[p].value = 0x100 + p
        dut.rx_ok[p].value = 0x200 + p
        dut.rx_bad[p].value = 0x300 + p
        dut.rx_seq_err[p].value = 0x400 + p
    dut.rst.value = 1
    axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)
    return axil


async def rd(axil: AxiLiteMaster, addr: int) -> int:
    return int.from_bytes((await axil.read(addr, 4)).data, "little")


async def wr(axil: AxiLiteMaster, addr: int, value: int) -> None:
    await axil.write(addr, value.to_bytes(4, "little"))


@cocotb.test(timeout_time=100, timeout_unit="us")
async def identity_status_and_counters(dut):
    axil = await setup(dut)
    assert await rd(axil, 0x00) == 0x41533032
    assert await rd(axil, 0x04) == 0x00010000
    assert await rd(axil, 0x08) == 0x45313047
    assert await rd(axil, 0x14) == 1514
    assert await rd(axil, 0x18) == 0x0003_0033
    for p in range(2):
        base = 0x20 + 0x10 * p
        assert [await rd(axil, base + 4 * i) for i in range(4)] == [0x100 + p, 0x200 + p, 0x300 + p, 0x400 + p]
    assert await rd(axil, 0x40) == 0


@cocotb.test(timeout_time=100, timeout_unit="us")
async def control_fields(dut):
    axil = await setup(dut)
    await wr(axil, 0x10, 0xFFFF_FFFF)
    assert await rd(axil, 0x10) == 0x8000_F773, "reserved CTRL bits must read 0"
    await wr(axil, 0x10, 0x0000_4221 | (1 << 31))
    await ClockCycles(dut.clk, 1)
    assert int(dut.gen_enable.value) == 0b01
    assert int(dut.gt_loopback[0].value) == 2
    assert int(dut.gt_loopback[1].value) == 2
    assert int(dut.gt_tx_polarity.value) == 0
    assert int(dut.gt_rx_polarity.value) == 0b01
    assert int(dut.gt_reset.value) == 1
    await wr(axil, 0x14, 9000)
    assert int(dut.frame_len.value) == 9000
    await wr(axil, 0x0C, 0xCAFEF00D)
    assert await rd(axil, 0x0C) == 0xCAFEF00D


def test_eth_sfp_regs() -> None:
    import sys
    sys.path.insert(0, str(ROOT / "lib" / "tb"))
    from sim_runner import run
    run("eth_sfp_regs", [Path(__file__).parents[1] / "rtl" / "eth_sfp_regs.sv"], "test_eth_sfp_regs",
        Path(__file__).parent)
