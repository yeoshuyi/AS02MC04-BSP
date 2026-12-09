# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_mac_rx (XGMII -> AXI4-Stream), 64- and 128-bit."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.axi import AxiStreamBus, AxiStreamSink
from cocotbext.eth import XgmiiFrame, XgmiiSource

sys.path.insert(0, str(Path(__file__).parent))
from xgmii_stream import ERROR, StreamBuilder, frame_bytes


class Tb:
    def __init__(self, dut, pause_every: int = 33, model_source: bool = True) -> None:
        self.dut = dut
        self.lanes = len(dut.xgmii_rxc)
        cocotb.start_soon(Clock(dut.clk, 6.4, unit="ns").start())
        self.source = XgmiiSource(dut.xgmii_rxd, dut.xgmii_rxc, dut.clk, dut.rst, dut.clk_en) if model_source else None
        self.sink = AxiStreamSink(AxiStreamBus.from_prefix(dut, "m_axis"), dut.clk, dut.rst)
        self.pause_every = pause_every
        if model_source:
            cocotb.start_soon(self.drive_clk_en())

    async def drive_clk_en(self) -> None:
        cycle = 0
        while True:
            self.dut.clk_en.value = int(cycle % self.pause_every != self.pause_every - 1)
            cycle += 1
            await RisingEdge(self.dut.clk)

    async def drive_words(self, words: list[tuple[int, int]]) -> None:
        """Drive raw words, pausing one cycle in pause_every like the gearbox."""
        cycle = 0
        for data, ctrl in words:
            while cycle % self.pause_every == self.pause_every - 1:
                self.dut.clk_en.value = 0
                cycle += 1
                await RisingEdge(self.dut.clk)
            self.dut.xgmii_rxd.value = data
            self.dut.xgmii_rxc.value = ctrl
            self.dut.clk_en.value = 1
            cycle += 1
            await RisingEdge(self.dut.clk)
        self.dut.clk_en.value = 0

    async def reset(self) -> None:
        if self.source is None:
            self.dut.clk_en.value = 0
            self.dut.xgmii_rxd.value = int.from_bytes(b"\x07" * self.lanes, "little")
            self.dut.xgmii_rxc.value = (1 << self.lanes) - 1
        self.dut.rst.value = 1
        await ClockCycles(self.dut.clk, 4)
        self.dut.rst.value = 0
        await ClockCycles(self.dut.clk, 2)

    async def recv(self) -> tuple[bytes, int]:
        frame = await self.sink.recv()
        tuser = frame.tuser if isinstance(frame.tuser, int) else frame.tuser[-1]
        return bytes(frame.tdata), tuser


def payload(rng: random.Random, length: int) -> bytes:
    return bytes(rng.getrandbits(8) for _ in range(length))


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def model_source_every_length(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(1)
    sent = [payload(rng, n) for n in range(60, 200)]
    for p in sent:
        await tb.source.send(XgmiiFrame.from_payload(p))
    for p in sent:
        assert await tb.recv() == (p, 0), f"{len(p)}-byte frame"


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def model_source_short_frames(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(3)
    sent = [payload(rng, n) for n in range(5, 60)]
    for p in sent:
        await tb.source.send(XgmiiFrame.from_payload(p, min_len=0))
    for p in sent:
        assert await tb.recv() == (p, 0)


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def tiny_frames_and_fcs_only_frames(dut):
    """Frames of 1..4 bytes are delivered; a frame of only an FCS has no data and is dropped."""
    tb = Tb(dut, model_source=False)
    await tb.reset()
    rng = random.Random(7)
    builder = StreamBuilder(tb.lanes)
    sent = []
    for n in (1, 2, 3, 4, 0, 1, 4):
        p = payload(rng, n)
        builder.add(frame_bytes(p), gap=12)
        if n:
            sent.append(p)
    marker = payload(rng, 64)
    builder.add(frame_bytes(marker), gap=12)
    cocotb.start_soon(tb.drive_words(builder.words()))
    for p in sent + [marker]:
        assert await tb.recv() == (p, 0), f"{len(p)}-byte frame"


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def every_start_lane_and_minimum_gaps(dut):
    """Starts on every 4-byte lane, gaps from 9 bytes (DIC minimum), frame end and start in one word."""
    tb = Tb(dut, model_source=False)
    await tb.reset()
    rng = random.Random(4)
    builder = StreamBuilder(tb.lanes)
    sent = []
    for i in range(400):
        p = payload(rng, rng.choice([60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 100, 255]))
        builder.add(frame_bytes(p), gap=rng.randint(9, 16) if i else 0)
        sent.append(p)
    cocotb.start_soon(tb.drive_words(builder.words()))
    for p in sent:
        assert await tb.recv() == (p, 0), f"{len(p)}-byte frame"


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def back_to_back_worst_case_throughput(dut):
    """300 frames whose length leaves one byte in the last word, all at the 9-byte minimum gap."""
    tb = Tb(dut, model_source=False)
    await tb.reset()
    rng = random.Random(5)
    builder = StreamBuilder(tb.lanes)
    length = 4 * tb.lanes + 1 - 4   # payload + FCS = whole words + 1 byte
    sent = [payload(rng, max(length, 61)) for _ in range(300)]
    for i, p in enumerate(sent):
        builder.add(frame_bytes(p), gap=9 if i else 0)
    cocotb.start_soon(tb.drive_words(builder.words()))
    for p in sent:
        assert await tb.recv() == (p, 0)


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def bad_fcs_and_error_character(dut):
    tb = Tb(dut, model_source=False)
    await tb.reset()
    rng = random.Random(6)
    builder = StreamBuilder(tb.lanes)
    good = payload(rng, 100)
    builder.add(frame_bytes(payload(rng, 100), fcs_ok=False), gap=0)
    errored = frame_bytes(payload(rng, 100))
    errored[50] = (ERROR, 1)
    builder.add(errored, gap=12)
    builder.add(frame_bytes(payload(rng, 61), fcs_ok=False), gap=9)   # bad FCS, FCS ends in a tail beat
    builder.add(frame_bytes(good), gap=9)
    cocotb.start_soon(tb.drive_words(builder.words()))
    assert (await tb.recv())[1] == 1, "corrupted FCS must set tuser"
    assert (await tb.recv())[1] == 1, "error character must set tuser"
    assert (await tb.recv())[1] == 1, "corrupted FCS must set tuser"
    assert await tb.recv() == (good, 0)


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def error_in_first_data_word(dut):
    """An error character before the first whole data word must still end in a frame with tuser set."""
    tb = Tb(dut, model_source=False)
    await tb.reset()
    rng = random.Random(8)
    builder = StreamBuilder(tb.lanes)
    for position in (0, 3, tb.lanes - 1):
        errored = frame_bytes(payload(rng, 100))
        errored[8 + position] = (ERROR, 1)      # 8 = start character and preamble
        builder.add(errored, gap=12)
    good = payload(rng, 100)
    builder.add(frame_bytes(good), gap=12)
    cocotb.start_soon(tb.drive_words(builder.words()))
    for position in (0, 3, tb.lanes - 1):
        assert (await tb.recv())[1] == 1, f"error character at data byte {position} lost the frame"
    assert await tb.recv() == (good, 0)


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_mac_rx(data_w: int) -> None:
    from sim_runner import ROOT, run
    run("bsp_eth_mac_rx", [ROOT / "lib/rtl/bsp_crc32_word.sv", ROOT / "lib/rtl/bsp_eth_mac_rx.sv"], "test_bsp_eth_mac_rx", Path(__file__).parent,
        {"DATA_W": data_w})
