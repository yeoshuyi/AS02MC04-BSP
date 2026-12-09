# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_axi4_ram, 32- and 256-bit data."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.axi import AxiBus, AxiMaster

BYTES = 4096


async def setup(dut, master: bool = True) -> AxiMaster | None:
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    axi = AxiMaster(AxiBus.from_prefix(dut, "s_axi"), dut.clk, dut.rst) if master else None
    if not master:
        for sig in ("awvalid", "wvalid", "bready", "arvalid", "rready"):
            getattr(dut, f"s_axi_{sig}").value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)
    return axi


@cocotb.test()
async def single_word_roundtrip(dut):
    axi = await setup(dut)
    await axi.write(0x40, (0xDEADBEEF).to_bytes(4, "little"))
    assert (await axi.read(0x40, 4)).data == (0xDEADBEEF).to_bytes(4, "little")


@cocotb.test()
async def incr_bursts_random(dut):
    axi = await setup(dut)
    model = bytearray((await axi.read(0, BYTES)).data)  # RAM contents persist between tests
    rng = random.Random(1)
    for _ in range(40):
        length = rng.randint(1, 1024)
        addr = rng.randrange(0, BYTES - length)
        data = bytes(rng.getrandbits(8) for _ in range(length))
        await axi.write(addr, data)
        model[addr:addr + length] = data
    for _ in range(40):
        length = rng.randint(1, 1024)
        addr = rng.randrange(0, BYTES - length)
        assert (await axi.read(addr, length)).data == bytes(model[addr:addr + length])


def random_pauses(seed: int, probability: float = 0.3):
    rng = random.Random(seed)
    while True:
        yield int(rng.random() < probability)


@cocotb.test()
async def random_stalls_on_every_channel(dut):
    """Reads and writes run at once while every channel stalls at random, VALID and READY alike."""
    axi = await setup(dut)
    for n, channel in enumerate((axi.write_if.aw_channel, axi.write_if.w_channel, axi.write_if.b_channel,
                                 axi.read_if.ar_channel, axi.read_if.r_channel)):
        channel.set_pause_generator(random_pauses(10 + n))
    rng = random.Random(7)
    half = BYTES // 2
    image = bytes(rng.getrandbits(8) for _ in range(half))
    await axi.write(half, image)
    model = bytearray((await axi.read(0, half)).data)
    writes, reads = [], []
    for _ in range(12):
        length = rng.randint(1, 300)
        addr = rng.randrange(0, half - length)
        data = bytes(rng.getrandbits(8) for _ in range(length))
        writes.append((addr, data, cocotb.start_soon(axi.write(addr, data))))
        length = rng.randint(1, 300)
        addr = rng.randrange(0, half - length)
        reads.append((addr, length, cocotb.start_soon(axi.read(half + addr, length))))
    for addr, length, task in reads:
        assert (await task).data == image[addr:addr + length]
    for addr, data, task in writes:     # one ID, so the bursts complete in issue order
        await task
        model[addr:addr + len(data)] = data
    assert (await axi.read(0, half)).data == bytes(model)


@cocotb.test()
async def narrow_transfers_and_strobes(dut):
    axi = await setup(dut)
    await axi.write(0x100, bytes(range(16)))
    await axi.write(0x101, b"\xAA\xBB", size=0)       # two 1-byte beats
    await axi.write(0x106, b"\xCC\xDD", size=1)       # one 2-byte beat
    expect = bytearray(range(16))
    expect[1:3] = b"\xAA\xBB"
    expect[6:8] = b"\xCC\xDD"
    assert (await axi.read(0x100, 16)).data == bytes(expect)
    assert (await axi.read(0x101, 3, size=0)).data == bytes(expect[1:4])


@cocotb.test()
async def address_aliases_modulo_size(dut):
    axi = await setup(dut)
    await axi.write(0x10, b"\x11\x22\x33\x44")
    assert (await axi.read(0x8000_0010, 4)).data == b"\x11\x22\x33\x44"


async def raw_burst(dut, write: bool, addr: int, burst: int, words: list[int]) -> list[int]:
    """Drive one full-width burst by hand (cocotbext-axi only issues INCR)."""
    p = "aw" if write else "ar"
    width = len(dut.s_axi_wstrb)
    getattr(dut, f"s_axi_{p}id").value = 1
    getattr(dut, f"s_axi_{p}addr").value = addr
    getattr(dut, f"s_axi_{p}len").value = len(words) - 1
    getattr(dut, f"s_axi_{p}size").value = width.bit_length() - 1
    getattr(dut, f"s_axi_{p}burst").value = burst
    getattr(dut, f"s_axi_{p}valid").value = 1
    await RisingEdge(dut.clk)
    while not int(getattr(dut, f"s_axi_{p}ready").value):
        await RisingEdge(dut.clk)
    getattr(dut, f"s_axi_{p}valid").value = 0
    out = []
    if write:
        dut.s_axi_wstrb.value = (1 << width) - 1
        for i, w in enumerate(words):
            dut.s_axi_wdata.value = w
            dut.s_axi_wlast.value = int(i == len(words) - 1)
            dut.s_axi_wvalid.value = 1
            await RisingEdge(dut.clk)
            while not int(dut.s_axi_wready.value):
                await RisingEdge(dut.clk)
        dut.s_axi_wvalid.value = 0
        dut.s_axi_bready.value = 1
        await RisingEdge(dut.clk)
        while not int(dut.s_axi_bvalid.value):
            await RisingEdge(dut.clk)
        assert int(dut.s_axi_bid.value) == 1
        dut.s_axi_bready.value = 0
    else:
        dut.s_axi_rready.value = 1
        while len(out) < len(words):
            await RisingEdge(dut.clk)
            if int(dut.s_axi_rvalid.value):
                out.append(int(dut.s_axi_rdata.value))
                assert int(dut.s_axi_rlast.value) == (len(out) == len(words))
                assert int(dut.s_axi_rid.value) == 1
        dut.s_axi_rready.value = 0
    await RisingEdge(dut.clk)
    return out


@cocotb.test()
async def wrap_and_fixed_bursts(dut):
    await setup(dut, master=False)
    width = len(dut.s_axi_wstrb)
    # WRAP x4 starting at beat 2 of a 4-beat window: beats go to words 2, 3, 0, 1 of the window.
    await raw_burst(dut, True, 0x400 + 2 * width, 0b10, [0xA, 0xB, 0xC, 0xD])
    assert await raw_burst(dut, False, 0x400, 0b01, [0] * 4) == [0xC, 0xD, 0xA, 0xB]
    # FIXED: every beat hits the same word, so the last one wins.
    await raw_burst(dut, True, 0x800, 0b00, [1, 2, 3])
    assert await raw_burst(dut, False, 0x800, 0b00, [0] * 2) == [3, 3]


@pytest.mark.parametrize("data_w", [32, 256])
def test_bsp_axi4_ram(data_w: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_axi4_ram", [ROOT / "lib/rtl/bsp_axi4_ram.sv"], "test_bsp_axi4_ram", Path(__file__).parent,
        {"BYTES": BYTES, "DATA_W": data_w})
