# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""cocotb tests for bsp_axil_i2c_reader (and bsp_i2c_master) against I2C EEPROM models."""
from __future__ import annotations

import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer
from cocotbext.axi import AxiLiteBus, AxiLiteMaster
from cocotbext.i2c import I2cMemory

REG_CONTROL, REG_STATUS, REG_DEVICE, REG_ADDRESS, REG_LENGTH, REG_DATA = 0x00, 0x04, 0x08, 0x0C, 0x10, 0x400
EEPROM_ADDR = 0x50


class Eeprom(I2cMemory):
    """I2cMemory with the address-pointer update masking whole bytes (0.1.2 masks bits instead),
    and that refuses data writes: the reader must never send any."""

    async def handle_write(self, data: int) -> None:
        assert self.addr_ptr >= 0, "data write to a read-only test target"
        shift = 8 * self.addr_ptr
        self.ptr = ((data << shift) | (self.ptr & ~(0xFF << shift))) % self.size
        self.addr_ptr -= 1


class Tb:
    def __init__(self, dut) -> None:
        self.dut = dut
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
        self.axil = AxiLiteMaster(AxiLiteBus.from_prefix(dut, "s_axil"), dut.clk, dut.rst)
        dut.stretch0.value = 0
        # Bus 0: a 24C64-style EEPROM (8 KiB, 2 address bytes). Bus 1: a 256-byte SFP-style memory.
        self.eeprom = Eeprom(sda=dut.sda0, sda_o=dut.dev0_sda_o, scl=dut.scl0, scl_o=dut.dev0_scl_o,
                                addr=EEPROM_ADDR, size=8192)
        self.sfp = Eeprom(sda=dut.sda1, sda_o=dut.dev1_sda_o, scl=dut.scl1, scl_o=dut.dev1_scl_o,
                             addr=EEPROM_ADDR, size=256)
        rng = random.Random(1)
        self.eeprom_data = bytes(rng.getrandbits(8) for _ in range(8192))
        self.sfp_data = bytes(rng.getrandbits(8) for _ in range(256))
        self.eeprom.write_mem(0, self.eeprom_data)
        self.sfp.write_mem(0, self.sfp_data)

    async def reset(self) -> None:
        self.dut.rst.value = 1
        await ClockCycles(self.dut.clk, 4)
        self.dut.rst.value = 0
        await ClockCycles(self.dut.clk, 2)

    async def wr(self, addr: int, value: int) -> None:
        await self.axil.write_dword(addr, value)

    async def rd(self, addr: int) -> int:
        return await self.axil.read_dword(addr)

    async def read_device(self, bus: int, device: int, address: int, length: int, addr_bytes: int) -> tuple[bytes, int]:
        """Runs one transaction; returns the data and the STATUS register."""
        await self.wr(REG_DEVICE, device)
        await self.wr(REG_ADDRESS, address)
        await self.wr(REG_LENGTH, length)
        await self.wr(REG_CONTROL, 1 | (addr_bytes << 4) | (bus << 8))
        while (status := await self.rd(REG_STATUS)) & 1:
            await Timer(5, unit="us")
        data = await self.axil.read(REG_DATA, (length + 3) & ~3)
        return bytes(data.data[:length]), status


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def random_reads_both_buses(dut):
    tb = Tb(dut)
    await tb.reset()
    rng = random.Random(2)
    for _ in range(6):
        address, length = rng.randrange(8192 - 256), rng.randint(1, 256)
        data, status = await tb.read_device(0, EEPROM_ADDR, address, length, addr_bytes=2)
        assert status == 0b010, f"STATUS={status:#x}"
        assert data == tb.eeprom_data[address:address + length], f"{address:#x}+{length}"
    data, status = await tb.read_device(1, EEPROM_ADDR, 0, 256, addr_bytes=1)
    assert status == 0b010 and data == tb.sfp_data


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def current_address_read(dut):
    """ADDR_BYTES = 0 continues from the device's pointer, which the previous read left behind."""
    tb = Tb(dut)
    await tb.reset()
    await tb.read_device(0, EEPROM_ADDR, 0x100, 16, addr_bytes=2)
    data, status = await tb.read_device(0, EEPROM_ADDR, 0, 8, addr_bytes=0)
    assert status == 0b010 and data == tb.eeprom_data[0x110:0x118]


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def absent_device_reports_nack(dut):
    tb = Tb(dut)
    await tb.reset()
    _, status = await tb.read_device(0, 0x23, 0, 4, addr_bytes=1)
    assert status == 0b110, f"STATUS={status:#x}"
    data, status = await tb.read_device(0, EEPROM_ADDR, 0x40, 4, addr_bytes=2)
    assert status == 0b010 and data == tb.eeprom_data[0x40:0x44], "a NACK must leave the bus usable"


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def missing_bus_reports_nack(dut):
    """A bus number the instance does not have must not fall through to another bus."""
    tb = Tb(dut)
    await tb.reset()
    for bus in (2, 3, 15):
        _, status = await tb.read_device(bus, EEPROM_ADDR, 0, 4, addr_bytes=1)
        assert status == 0b110, f"bus {bus}: STATUS={status:#x}"
    data, status = await tb.read_device(1, EEPROM_ADDR, 0x10, 4, addr_bytes=1)
    assert status == 0b010 and data == tb.sfp_data[0x10:0x14]


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def setup_writes_while_busy_are_ignored(dut):
    """Changing DEVICE, ADDRESS or LENGTH during a transaction must not alter the one in flight."""
    tb = Tb(dut)
    await tb.reset()
    await tb.wr(REG_DEVICE, EEPROM_ADDR)
    await tb.wr(REG_ADDRESS, 0x0200)
    await tb.wr(REG_LENGTH, 16)
    await tb.wr(REG_CONTROL, 1 | (2 << 4))
    await Timer(30, unit="us")                    # inside the address phase
    assert await tb.rd(REG_STATUS) & 1, "the transaction ended too early for this test"
    await tb.wr(REG_DEVICE, 0x23)
    await tb.wr(REG_ADDRESS, 0x0000)
    await tb.wr(REG_LENGTH, 2)
    assert (await tb.rd(REG_DEVICE), await tb.rd(REG_ADDRESS), await tb.rd(REG_LENGTH)) == (EEPROM_ADDR, 0x200, 16)
    while (status := await tb.rd(REG_STATUS)) & 1:
        await Timer(5, unit="us")
    assert status == 0b010, f"STATUS={status:#x}"
    data = await tb.axil.read(REG_DATA, 16)
    assert bytes(data.data) == tb.eeprom_data[0x200:0x210]


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def clock_stretching(dut):
    """The target holds SCL low after random falling edges; the transfer must still be exact."""
    tb = Tb(dut)
    await tb.reset()

    async def stretcher() -> None:
        rng = random.Random(3)
        while True:
            await FallingEdge(dut.scl0)
            if rng.random() < 0.3:
                dut.stretch0.value = 1
                await Timer(rng.randint(1, 8), unit="us")
                dut.stretch0.value = 0

    cocotb.start_soon(stretcher())
    data, status = await tb.read_device(0, EEPROM_ADDR, 0x1234, 32, addr_bytes=2)
    assert status == 0b010 and data == tb.eeprom_data[0x1234:0x1254]


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def stuck_clock_times_out(dut):
    """A target that holds SCL low for good must not hang the reader: it gives up after the stretch
    timeout (50 us in this testbench), reports it, and works again once the bus is released."""
    tb = Tb(dut)
    await tb.reset()

    async def hold_scl() -> None:
        for _ in range(5):
            await FallingEdge(dut.scl0)
        dut.stretch0.value = 1

    cocotb.start_soon(hold_scl())
    _, status = await tb.read_device(0, EEPROM_ADDR, 0x80, 8, addr_bytes=2)
    assert status == 0b1010, f"STATUS={status:#x}, expected done and timeout"
    dut.stretch0.value = 0
    data, status = await tb.read_device(0, EEPROM_ADDR, 0x80, 8, addr_bytes=2)
    assert status == 0b010, f"STATUS={status:#x}"
    assert data == tb.eeprom_data[0x80:0x88]


@cocotb.test(timeout_time=5, timeout_unit="ms")
async def recovery_stays_with_the_bus_that_timed_out(dut):
    """A transaction on another bus in between must not use up the recovery STOP of the stuck bus."""
    tb = Tb(dut)
    await tb.reset()

    async def hold_scl() -> None:
        for _ in range(5):
            await FallingEdge(dut.scl0)
        dut.stretch0.value = 1

    cocotb.start_soon(hold_scl())
    _, status = await tb.read_device(0, EEPROM_ADDR, 0x80, 8, addr_bytes=2)
    assert status == 0b1010, f"STATUS={status:#x}"
    dut.stretch0.value = 0
    data, status = await tb.read_device(1, EEPROM_ADDR, 0x10, 4, addr_bytes=1)
    assert status == 0b010 and data == tb.sfp_data[0x10:0x14]
    data, status = await tb.read_device(0, EEPROM_ADDR, 0x80, 8, addr_bytes=2)
    assert status == 0b010, f"bus 0 after a read on bus 1: STATUS={status:#x}"
    assert data == tb.eeprom_data[0x80:0x88]


def test_bsp_axil_i2c_reader() -> None:
    sys.path.insert(0, str(Path(__file__).parent))
    from sim_runner import ROOT, run
    run("tb_bsp_axil_i2c_reader",
        [ROOT / "lib/rtl/bsp_i2c_master.sv", ROOT / "lib/rtl/bsp_axil_i2c_reader.sv",
         Path(__file__).parent / "tb_bsp_axil_i2c_reader.sv"],
        "test_bsp_axil_i2c_reader", Path(__file__).parent)
