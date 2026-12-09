# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_axil_demux: three 4 KiB windows, each backed by an AXI4-Lite RAM model."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotbext.axi import AxiLiteBus, AxiLiteMaster, AxiLiteRam, AxiResp

WINDOW = 0x1000


class Tb:
    def __init__(self, dut) -> None:
        self.dut = dut
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
        self.axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
        self.rams = [AxiLiteRam(AxiLiteBus.from_prefix(dut, f"m{n}_axil"), dut.clk, dut.rst, size=WINDOW)
                     for n in range(3)]

    async def reset(self) -> None:
        self.dut.rst.value = 1
        await ClockCycles(self.dut.clk, 4)
        self.dut.rst.value = 0
        await ClockCycles(self.dut.clk, 2)


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def writes_reach_only_their_window(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(1)
    images = [bytearray(WINDOW) for _ in range(3)]
    for _ in range(300):
        addr = rng.randrange(3 * WINDOW // 4) * 4
        value = rng.getrandbits(32)
        await tb.axil.write_dword(addr, value)
        images[addr // WINDOW][addr % WINDOW:addr % WINDOW + 4] = value.to_bytes(4, "little")
    for n in range(3):
        assert tb.rams[n].read(0, WINDOW) == bytes(images[n]), f"slave {n} holds data for another window"
        for _ in range(16):
            offset = rng.randrange(WINDOW // 4) * 4
            assert await tb.axil.read_dword(n * WINDOW + offset) == int.from_bytes(images[n][offset:offset + 4], "little")


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def concurrent_traffic(dut):
    tb = Tb(dut)
    await tb.reset()
    writes = [cocotb.start_soon(tb.axil.write_dword(n * WINDOW + 4 * i, n << 16 | i)) for i in range(20) for n in range(3)]
    for w in writes:
        await w
    reads = [(n, i, cocotb.start_soon(tb.axil.read_dword(n * WINDOW + 4 * i))) for i in range(20) for n in range(3)]
    for n, i, r in reads:
        assert await r == n << 16 | i


def random_pauses(seed: int, probability: float = 0.3):
    rng = random.Random(seed)
    while True:
        yield int(rng.random() < probability)


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def random_stalls_on_both_sides(dut):
    """The master and every slave stall each channel at random; decode errors are mixed in."""
    tb = Tb(dut)
    await tb.reset()
    ports = [tb.axil] + tb.rams
    for n, port in enumerate(ports):
        for m, channel in enumerate((port.write_if.aw_channel, port.write_if.w_channel, port.write_if.b_channel,
                                     port.read_if.ar_channel, port.read_if.r_channel)):
            channel.set_pause_generator(random_pauses(10 * n + m))
    rng = random.Random(3)
    addrs = [4 * a for a in rng.sample(range(WINDOW), 100)]    # a quarter of them unmapped
    image = {addr: rng.getrandbits(32) for addr in addrs}
    writes = [(addr, cocotb.start_soon(tb.axil.write(addr, image[addr].to_bytes(4, "little")))) for addr in addrs]
    for addr, task in writes:
        assert (await task).resp == (AxiResp.OKAY if addr < 3 * WINDOW else AxiResp.DECERR), f"{addr:#x}"
    image = {addr: value for addr, value in image.items() if addr < 3 * WINDOW}
    reads = [(addr, cocotb.start_soon(tb.axil.read_dword(addr))) for addr in image]
    for addr, task in reads:
        assert await task == image[addr], f"{addr:#x}"


@cocotb.test(timeout_time=1, timeout_unit="ms")
async def unmapped_addresses_decode_error(dut):
    tb = Tb(dut)
    await tb.reset()
    for addr in (3 * WINDOW, 0x10000, 0xFFFF_FFFC):
        assert (await tb.axil.write(addr, b"\x01\x02\x03\x04")).resp == AxiResp.DECERR
        result = await tb.axil.read(addr, 4)
        assert result.resp == AxiResp.DECERR and bytes(result.data) == bytes(4)
    await tb.axil.write_dword(0x10, 0x1234)
    assert await tb.axil.read_dword(0x10) == 0x1234, "mapped slaves must work after a decode error"


def test_bsp_axil_demux() -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("tb_bsp_axil_demux", [ROOT / "lib/rtl/bsp_axil_demux.sv", Path(__file__).parent / "tb_bsp_axil_demux.sv"],
        "test_bsp_axil_demux", Path(__file__).parent)
