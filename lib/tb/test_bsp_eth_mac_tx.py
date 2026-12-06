# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_mac_tx (AXI4-Stream -> XGMII), 64- and 128-bit."""
from __future__ import annotations

import itertools
import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.axi import AxiStreamBus, AxiStreamFrame, AxiStreamSource
from cocotbext.eth import XgmiiSink

IDLE, START, TERM, ERROR = 0x07, 0xFB, 0xFD, 0xFE


class Tb:
    def __init__(self, dut) -> None:
        self.dut = dut
        self.lanes = len(dut.xgmii_txc)
        cocotb.start_soon(Clock(dut.clk, 6.4, unit="ns").start())
        self.source = AxiStreamSource(AxiStreamBus.from_prefix(dut, "s_axis"), dut.clk, dut.rst)
        self.sink = XgmiiSink(dut.xgmii_txd, dut.xgmii_txc, dut.clk, dut.rst, dut.clk_en)
        self.min_ifg = None
        self.misplaced_starts = 0
        cocotb.start_soon(self.drive_clk_en())
        cocotb.start_soon(self.monitor_ifg())

    async def drive_clk_en(self) -> None:
        """Pause one cycle in 33, like the 64b/66b gearbox, plus occasional random pauses."""
        rng = random.Random(3)
        cycle = 0
        while True:
            self.dut.clk_en.value = int(cycle % 33 != 32 and rng.random() > 0.05)
            cycle += 1
            await RisingEdge(self.dut.clk)

    async def monitor_ifg(self) -> None:
        """Measure the gap from each terminate character (inclusive) to the next start character."""
        gap = None
        while True:
            await RisingEdge(self.dut.clk)
            if not int(self.dut.clk_en.value) or int(self.dut.rst.value):
                continue
            data, ctrl = int(self.dut.xgmii_txd.value), int(self.dut.xgmii_txc.value)
            for lane in range(self.lanes):
                byte, is_ctrl = (data >> (8 * lane)) & 0xFF, (ctrl >> lane) & 1
                if is_ctrl and byte == START:
                    if lane != self.lanes - 8:
                        self.misplaced_starts += 1
                    if gap is not None:
                        self.min_ifg = gap if self.min_ifg is None else min(self.min_ifg, gap)
                    gap = None
                elif is_ctrl and byte == TERM:
                    gap = 1
                elif gap is not None:
                    gap += 1

    async def reset(self) -> None:
        self.dut.rst.value = 1
        await ClockCycles(self.dut.clk, 4)
        self.dut.rst.value = 0
        await ClockCycles(self.dut.clk, 2)

    async def send_and_check(self, payloads: list[bytes]) -> None:
        for p in payloads:
            await self.source.send(AxiStreamFrame(p))
        for p in payloads:
            frame = await self.sink.recv()
            assert frame.check_fcs(), f"bad FCS for {len(p)}-byte frame"
            assert frame.get_payload() == p.ljust(60, b"\x00")


def payload(rng: random.Random, length: int) -> bytes:
    return bytes(rng.getrandbits(8) for _ in range(length))


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def every_length_1_to_129(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(1)
    await tb.send_and_check([payload(rng, n) for n in range(1, 130)])
    assert tb.misplaced_starts == 0
    assert tb.min_ifg is not None and tb.min_ifg >= 12, f"min IFG {tb.min_ifg}"


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def large_frames(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(2)
    await tb.send_and_check([payload(rng, n) for n in (1514, 9000, 1500, 64)])


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def tuser_forces_bad_fcs(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(4)
    for length in (20, 61, 300):
        await tb.source.send(AxiStreamFrame(payload(rng, length), tuser=1))
        frame = await tb.sink.recv()
        assert not frame.check_fcs()
    await tb.send_and_check([payload(rng, 100)])


@cocotb.test(timeout_time=2, timeout_unit="ms")
async def gap_mid_frame_aborts_with_error(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(5)
    tb.source.set_pause_generator(iter([0] * 6 + [1] * 3 + [0] * 10_000))
    await tb.source.send(AxiStreamFrame(payload(rng, 200)))
    frame = await tb.sink.recv()
    errors = [b for b, c in zip(frame.data, frame.ctrl) if c and b == ERROR]
    assert errors, "aborted frame must carry an XGMII error character"
    tb.source.set_pause_generator(itertools.repeat(0))  # clear_pause_generator() keeps the last pause state
    await tb.send_and_check([payload(rng, 100)])


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_mac_tx(data_w: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_eth_mac_tx", [ROOT / "lib/rtl/bsp_crc32_word.sv", ROOT / "lib/rtl/bsp_eth_mac_tx.sv"], "test_bsp_eth_mac_tx", Path(__file__).parent,
        {"DATA_W": data_w})
