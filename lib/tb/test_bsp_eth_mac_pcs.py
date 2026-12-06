# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_eth_mac_pcs (64/128-bit): AXI4-Stream -> MAC -> PCS -> serial loopback -> MAC."""
from __future__ import annotations

import itertools
import random
import sys
from pathlib import Path

import cocotb
import pytest
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge
from cocotbext.axi import AxiStreamBus, AxiStreamFrame, AxiStreamSink, AxiStreamSource

RTL = ("bsp_crc32_word", "bsp_eth_mac_tx", "bsp_eth_mac_rx", "bsp_baser_encoder", "bsp_baser_decoder",
       "bsp_baser_scrambler", "bsp_baser_descrambler", "bsp_baser_tx_gearbox", "bsp_baser_rx_gearbox",
       "bsp_baser_block_lock", "bsp_eth_pcs", "bsp_eth_mac_pcs")


async def serial_loopback(dut, offset_bits: int) -> None:
    width = len(dut.serdes_tx_data)
    pending, count = 0, offset_bits
    while True:
        await RisingEdge(dut.tx_clk)
        pending |= int(dut.serdes_tx_data.value) << count
        dut.serdes_rx_data.value = pending & ((1 << width) - 1)
        pending >>= width


async def setup(dut, offset_bits: int) -> tuple[AxiStreamSource, AxiStreamSink]:
    cocotb.start_soon(Clock(dut.tx_clk, 6.4, unit="ns").start())
    cocotb.start_soon(Clock(dut.rx_clk, 6.4, unit="ns").start())
    dut.serdes_rx_data.value = 0
    source = AxiStreamSource(AxiStreamBus.from_prefix(dut, "s_axis_tx"), dut.tx_clk, dut.tx_rst)
    sink = AxiStreamSink(AxiStreamBus.from_prefix(dut, "m_axis_rx"), dut.rx_clk, dut.rx_rst)
    cocotb.start_soon(serial_loopback(dut, offset_bits))
    dut.tx_rst.value = 1
    dut.rx_rst.value = 1
    await ClockCycles(dut.tx_clk, 4)
    dut.tx_rst.value = 0
    dut.rx_rst.value = 0
    for _ in range(20_000):
        await RisingEdge(dut.rx_clk)
        if int(dut.rx_block_lock.value):
            return source, sink
    raise AssertionError("no block lock")


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def frames_survive_the_link(dut):
    source, sink = await setup(dut, 23)
    rng = random.Random(1)
    sent = [bytes(rng.getrandbits(8) for _ in range(n)) for n in itertools.chain(range(60, 140), [1514, 9000])]
    for p in sent:
        await source.send(AxiStreamFrame(p))
    for p in sent:
        frame = await sink.recv()
        assert bytes(frame.tdata) == p, f"{len(p)}-byte frame corrupted"
        assert not frame.tuser, "good frame flagged bad"


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def short_frames_are_padded(dut):
    source, sink = await setup(dut, 40)
    for n in (1, 14, 59):
        await source.send(AxiStreamFrame(bytes(range(n))))
        frame = await sink.recv()
        assert bytes(frame.tdata) == bytes(range(n)).ljust(60, b"\x00")


@pytest.mark.parametrize("data_w", [64, 128])
def test_bsp_eth_mac_pcs(data_w: int) -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("bsp_eth_mac_pcs", [ROOT / "lib/rtl" / f"{m}.sv" for m in RTL], "test_bsp_eth_mac_pcs",
        Path(__file__).parent, {"DATA_W": data_w})
