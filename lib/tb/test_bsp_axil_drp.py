# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_axil_drp against a DRP register-file model with random latency."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.axi import AxiLiteBus, AxiLiteMaster, AxiResp

SLOW_ADDR = 0xFE      # answers after SLOW_CYCLES, longer than the bridge's TIMEOUT (64)
SLOW_CYCLES = 100


class DrpModel:
    """256 x 16-bit registers; DRDY 1..20 cycles after DEN. Address 0xFF never answers, SLOW_ADDR answers
    late. Like a real DRP port (UG580) it cannot take a new DEN before its DRDY; one that arrives anyway is
    recorded in den_while_busy."""

    def __init__(self, dut) -> None:
        self.dut = dut
        self.regs = [0] * 256
        self.rng = random.Random(1)
        self.den_while_busy = 0
        dut.drp_rdy.value = 0
        dut.drp_do.value = 0
        cocotb.start_soon(self.run())

    async def run(self) -> None:
        while True:
            await RisingEdge(self.dut.clk)
            if not int(self.dut.drp_en.value):
                continue
            addr, we, di = int(self.dut.drp_addr.value), int(self.dut.drp_we.value), int(self.dut.drp_di.value)
            if addr == 0xFF:
                continue
            for _ in range(SLOW_CYCLES if addr == SLOW_ADDR else self.rng.randint(1, 20)):
                await RisingEdge(self.dut.clk)
                self.den_while_busy += int(self.dut.drp_en.value)
            if we:
                self.regs[addr] = di
            self.dut.drp_do.value = self.regs[addr]
            self.dut.drp_rdy.value = 1
            await RisingEdge(self.dut.clk)
            self.dut.drp_rdy.value = 0


class Tb:
    def __init__(self, dut) -> None:
        self.dut = dut
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
        self.axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
        self.drp = DrpModel(dut)

    async def reset(self) -> None:
        self.dut.rst.value = 1
        await ClockCycles(self.dut.clk, 4)
        self.dut.rst.value = 0
        await ClockCycles(self.dut.clk, 2)


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def write_then_read_every_register(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(2)
    values = {a: rng.getrandbits(16) for a in range(SLOW_ADDR)}
    for a, v in values.items():
        await tb.axil.write_dword(4 * a, v | 0xABCD0000)   # upper bits are ignored
    assert tb.drp.regs[:SLOW_ADDR] == [values[a] for a in range(SLOW_ADDR)]
    for a in rng.sample(range(SLOW_ADDR), 64):
        assert await tb.axil.read_dword(4 * a) == values[a]


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def concurrent_reads_and_writes(dut):
    tb = Tb(dut)
    await tb.reset()
    writes = [cocotb.start_soon(tb.axil.write_dword(4 * a, a * 3)) for a in range(16)]
    reads = [cocotb.start_soon(tb.axil.read_dword(4 * (100 + a))) for a in range(16)]
    for w in writes:
        await w
    for r in reads:
        assert await r == 0
    assert tb.drp.regs[:16] == [a * 3 for a in range(16)]
    assert tb.drp.den_while_busy == 0


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def errors(dut):
    tb = Tb(dut)
    await tb.reset()
    result = await tb.axil.read(4 * 0xFF, 4)
    assert result.resp == AxiResp.SLVERR, "a DRP that never answers must time out with SLVERR"
    result = await tb.axil.write(4 * 0x10, b"\x12")
    assert result.resp == AxiResp.SLVERR, "a partial write must be refused"
    assert tb.drp.regs[0x10] == 0
    assert await tb.axil.read_dword(4 * 0x10) == 0, "the bridge must work after an error"


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def late_answer_does_not_leak_into_the_next_access(dut):
    tb = Tb(dut)
    await tb.reset()
    tb.drp.regs[SLOW_ADDR] = 0xDEAD
    tb.drp.regs[0x20] = 0x1234
    result = await tb.axil.read(4 * SLOW_ADDR, 4)
    assert result.resp == AxiResp.SLVERR, "an answer slower than TIMEOUT must end with SLVERR"
    # Issued straight away, while the port is still busy with the abandoned read.
    result = await tb.axil.read(4 * 0x20, 4)
    assert result.resp == AxiResp.OKAY
    assert int.from_bytes(result.data, "little") == 0x1234, "the late DRDY completed the next read"
    assert tb.drp.den_while_busy == 0, "DEN was asserted before the port answered the previous access"
    await tb.axil.write_dword(4 * 0x21, 0x5678)
    assert tb.drp.regs[0x21] == 0x5678


def test_bsp_axil_drp() -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_axil_drp", [ROOT / "lib/rtl/bsp_axil_drp.sv"], "test_bsp_axil_drp", Path(__file__).parent,
        {"TIMEOUT": 64})
