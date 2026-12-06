# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_pcs (64/128-bit): TX -> serial channel model -> RX, plus a reference decode."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.eth import XgmiiFrame, XgmiiSink, XgmiiSource
from cocotbext.eth.constants import BaseRBlockType, BaseRSync

MASK64 = (1 << 64) - 1


class Channel:
    """Loops serdes_tx_data back to serdes_rx_data with a bit offset and optional bit errors."""

    def __init__(self, dut, offset_bits: int) -> None:
        self.dut = dut
        self.width = len(dut.serdes_tx_data)
        self.mask = (1 << self.width) - 1
        self.bits = 0          # pending bits, oldest at bit 0
        self.count = offset_bits
        self.garble_words = 0  # replace this many upcoming words with random bits
        self.rng = random.Random(offset_bits)
        self.tx_words: list[int] = []

    async def run(self) -> None:
        while True:
            await RisingEdge(self.dut.tx_clk)
            word = int(self.dut.serdes_tx_data.value)
            self.tx_words.append(word)
            if self.garble_words:
                word = self.rng.getrandbits(self.width)
                self.garble_words -= 1
            self.bits |= word << self.count
            self.dut.serdes_rx_data.value = self.bits & self.mask
            self.bits >>= self.width


class Tb:
    def __init__(self, dut, offset_bits: int) -> None:
        self.dut = dut
        cocotb.start_soon(Clock(dut.tx_clk, 6.4, unit="ns").start())
        cocotb.start_soon(Clock(dut.rx_clk, 6.4, unit="ns").start())
        self.source = XgmiiSource(dut.xgmii_txd, dut.xgmii_txc, dut.tx_clk, dut.tx_rst, dut.tx_ready)
        self.sink = XgmiiSink(dut.xgmii_rxd, dut.xgmii_rxc, dut.rx_clk, dut.rx_rst, dut.rx_valid)
        self.channel = Channel(dut, offset_bits)
        dut.serdes_rx_data.value = 0
        cocotb.start_soon(self.channel.run())

    async def reset(self) -> None:
        self.dut.tx_rst.value = 1
        self.dut.rx_rst.value = 1
        await ClockCycles(self.dut.tx_clk, 4)
        self.dut.tx_rst.value = 0
        self.dut.rx_rst.value = 0

    async def wait_lock(self, max_cycles: int = 20_000) -> None:
        for _ in range(max_cycles):
            await RisingEdge(self.dut.rx_clk)
            if int(self.dut.rx_block_lock.value):
                return
        raise AssertionError("no block lock")


def block_offset(stream: int, nbits: int) -> int:
    """Find the bit offset at which every 66-bit block has a valid sync header."""
    for offset in range(66):
        if all(((stream >> pos) & 0b11) in (0b01, 0b10) for pos in range(offset, nbits - 66, 66)):
            return offset
    raise AssertionError("no block alignment with valid sync headers")


def reference_decode(words: list[int], width: int) -> list[bytes]:
    """Decode the TX bit stream per IEEE 802.3 clause 49, independently of the RTL decoder.

    Returns the frames (preamble included, start character excluded) found in the stream."""
    stream, nbits = 0, 0
    for i, w in enumerate(words):
        stream |= w << (width * i)
        nbits += width
    offset = block_offset(stream, nbits)
    history = 0  # last 58 received payload bits (descrambler state), bit 57 most recent
    frames, frame = [], None
    for pos in range(offset, nbits - 66, 66):
        header = (stream >> pos) & 0b11
        scrambled = (stream >> (pos + 2)) & MASK64
        payload = 0
        for i in range(64):
            bit = (scrambled >> i) & 1
            payload |= (bit ^ ((history >> 19) & 1) ^ (history & 1)) << i
            history = (history >> 1) | (bit << 57)
        assert header in (BaseRSync.DATA, BaseRSync.CTRL), f"invalid sync header at block {pos // 66}"
        b = payload.to_bytes(8, "little")
        if header == BaseRSync.DATA:
            if frame is not None:
                frame += b
            continue
        block_type = b[0]
        if block_type == BaseRBlockType.START_0:
            frame = bytearray(b[1:])
        elif block_type == BaseRBlockType.START_4:
            frame = bytearray(b[5:])
        elif frame is not None and block_type in TERM_LANE:
            frame += b[1:1 + TERM_LANE[block_type]]
            frames.append(bytes(frame))
            frame = None
    return frames


TERM_LANE = {getattr(BaseRBlockType, f"TERM_{k}"): k for k in range(8)}


def payload(rng: random.Random, length: int) -> bytes:
    return bytes(rng.getrandbits(8) for _ in range(length))


async def run_frames(tb: Tb, rng: random.Random, lengths: list[int]) -> list[XgmiiFrame]:
    sent = [XgmiiFrame.from_payload(payload(rng, n)) for n in lengths]
    for f in sent:
        await tb.source.send(XgmiiFrame(bytes(f.data)))
    for f in sent:
        rx = await tb.sink.recv()
        assert bytes(rx.data) == bytes(f.data), f"frame of {len(f.data)} bytes corrupted"
    return sent


@cocotb.test(timeout_time=3, timeout_unit="ms")
async def loopback_with_bit_offsets(dut):
    for offset in (0, 1, 17, 63):
        tb = Tb(dut, offset)
        await tb.reset()
        await tb.wait_lock()
        await run_frames(tb, random.Random(offset), list(range(60, 90)) + [1514])


@cocotb.test(timeout_time=3, timeout_unit="ms")
async def tx_stream_matches_reference_decoder(dut):
    tb = Tb(dut, 5)
    await tb.reset()
    await tb.wait_lock()
    tb.source.force_offset_start = True  # exercise lane-4 start blocks as well
    start = len(tb.channel.tx_words)
    sent = await run_frames(tb, random.Random(7), [60, 61, 62, 63, 64, 65, 66, 67, 200])
    await ClockCycles(dut.tx_clk, 50)
    decoded = reference_decode(tb.channel.tx_words[start:], tb.channel.width)
    expect = [bytes(f.data[1:]) for f in sent]  # XgmiiFrame data starts with the start character
    assert decoded[-len(expect):] == expect, "TX stream does not decode per clause 49"


@cocotb.test(timeout_time=3, timeout_unit="ms")
async def relock_after_header_errors(dut):
    tb = Tb(dut, 30)
    await tb.reset()
    await tb.wait_lock()
    tb.channel.garble_words = 100
    for _ in range(200):
        await RisingEdge(dut.rx_clk)
        if not int(dut.rx_block_lock.value):
            break
    else:
        raise AssertionError("block lock not lost after sustained header errors")
    await tb.wait_lock()
    await run_frames(tb, random.Random(9), [100, 1500])


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_pcs(data_w: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    rtl = ROOT / "lib/rtl"
    run("bsp_eth_pcs",
        [rtl / f"{m}.sv" for m in ("bsp_baser_encoder", "bsp_baser_decoder", "bsp_baser_scrambler",
                                   "bsp_baser_descrambler", "bsp_baser_tx_gearbox", "bsp_baser_rx_gearbox",
                                   "bsp_baser_block_lock", "bsp_eth_pcs")],
        "test_bsp_eth_pcs", Path(__file__).parent, {"DATA_W": data_w})
