# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Python binding for libas02dma, the kernel-bypass driver of the AS02MC04 pcie_dma example.

    from as02dma import Card
    with Card.open(mock=True) as card:          # or Card.open() / Card.open("0000:01:00.0")
        print(card.read32(Card.REG_ID), card.sysmon())
        card.dma_write(0, b"hello")
        assert card.dma_read(0, 5) == b"hello"

The shared library is found through $AS02DMA_LIB, then ../build/libas02dma.so next to this file, then the
system library path (`make install`).
"""
from __future__ import annotations

import ctypes
import errno
import os
import time
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING

# Only for type checkers: importing typing.Self at run time needs Python 3.11, and 3.10 is supported.
if TYPE_CHECKING:
    from typing import Self


class As02Error(OSError):
    pass


class _Sysmon(ctypes.Structure):
    _fields_ = [("temperature_c", ctypes.c_double), ("vccint_v", ctypes.c_double),
                ("vccaux_v", ctypes.c_double), ("vccbram_v", ctypes.c_double)]


@dataclass(frozen=True)
class Sysmon:
    temperature_c: float
    vccint_v: float
    vccaux_v: float
    vccbram_v: float


def _load() -> ctypes.CDLL:
    candidates = [os.environ.get("AS02DMA_LIB"), str(Path(__file__).resolve().parent.parent / "build" / "libas02dma.so"),
                  "libas02dma.so"]
    errors = []
    for path in filter(None, candidates):
        try:
            lib = ctypes.CDLL(path)
            break
        except OSError as e:
            errors.append(str(e))
    else:
        raise As02Error(f"libas02dma not found (build it with `make -C sw/as02dma`): {'; '.join(errors)}")

    dev_pp = ctypes.POINTER(ctypes.c_void_p)
    signatures = {
        "as02_open_vfio": (ctypes.c_int, [dev_pp, ctypes.c_char_p]),
        "as02_open_mock": (ctypes.c_int, [dev_pp]),
        "as02_close": (None, [ctypes.c_void_p]),
        "as02_name": (ctypes.c_char_p, [ctypes.c_void_p]),
        "as02_read32": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]),
        "as02_write32": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint32]),
        "as02_read_engine32": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]),
        "as02_read_sysmon": (ctypes.c_int, [ctypes.c_void_p, ctypes.POINTER(_Sysmon)]),
        "as02_check_identity": (ctypes.c_int, [ctypes.c_void_p]),
        "as02_dma_write": (ctypes.c_long, [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t]),
        "as02_dma_read": (ctypes.c_long, [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t]),
        "as02_strerror": (ctypes.c_char_p, [ctypes.c_int]),
    }
    for name, (restype, argtypes) in signatures.items():
        fn = getattr(lib, name)
        fn.restype = restype
        fn.argtypes = argtypes
    return lib


class Card:
    """One open card (or the mock). Mirrors include/as02dma.h."""

    REG_ID, REG_VERSION, REG_EXAMPLE, REG_SCRATCH, REG_LED, REG_STATUS, REG_CYCLES = 0x00, 0x04, 0x08, 0x0C, 0x10, 0x14, 0x18
    ID, EXAMPLE_PDMA = 0x41533032, 0x50444D41
    MEMORY_BYTES = 512 * 1024
    ETH_BASE = 0x2000      # Ethernet test ports (design version 1.1 and later)
    SYSMON_BASE = 0x1000   # SYSMONE4 DRP register n at SYSMON_BASE + 4 * n

    _lib: ctypes.CDLL | None = None

    def __init__(self, handle: ctypes.c_void_p, lib: ctypes.CDLL) -> None:
        self._dev = handle
        self._lib_ref = lib

    @classmethod
    def open(cls, bdf: str | None = None, mock: bool = False) -> Card:
        if cls._lib is None:
            cls._lib = _load()
        lib = cls._lib
        handle = ctypes.c_void_p()
        rc = lib.as02_open_mock(ctypes.byref(handle)) if mock else \
            lib.as02_open_vfio(ctypes.byref(handle), bdf.encode() if bdf else None)
        if rc:
            raise As02Error(-rc, lib.as02_strerror(rc).decode())
        return cls(handle, lib)

    def close(self) -> None:
        if self._dev:
            self._lib_ref.as02_close(self._dev)
            self._dev = None

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *exc: object) -> None:
        self.close()

    def _handle(self) -> ctypes.c_void_p:
        # A closed handle would reach the library as NULL and crash the interpreter.
        if not self._dev:
            raise As02Error(errno.EBADF, "card is closed")
        return self._dev

    @staticmethod
    def _addr32(addr: int) -> int:
        # ctypes would silently keep the low 32 bits and reach a different register.
        if not 0 <= addr <= 0xFFFFFFFF:
            raise As02Error(errno.EINVAL, f"register address {addr:#x} is outside 32 bits")
        return addr

    def _check(self, rc: int) -> int:
        if rc < 0:
            raise As02Error(-rc, self._lib_ref.as02_strerror(rc).decode())
        return rc

    @property
    def name(self) -> str:
        return self._lib_ref.as02_name(self._handle()).decode()

    def read32(self, addr: int) -> int:
        value = ctypes.c_uint32()
        self._check(self._lib_ref.as02_read32(self._handle(), self._addr32(addr), ctypes.byref(value)))
        return value.value

    def write32(self, addr: int, value: int) -> None:
        self._check(self._lib_ref.as02_write32(self._handle(), self._addr32(addr), value & 0xFFFFFFFF))

    def read_engine32(self, addr: int) -> int:
        """A DMA engine (XDMA BAR) register; the read-to-clear channel status registers raise EPERM."""
        value = ctypes.c_uint32()
        self._check(self._lib_ref.as02_read_engine32(self._handle(), self._addr32(addr), ctypes.byref(value)))
        return value.value

    def identity_ok(self) -> bool:
        return self._lib_ref.as02_check_identity(self._handle()) == 0

    def sysmon(self) -> Sysmon:
        raw = _Sysmon()
        self._check(self._lib_ref.as02_read_sysmon(self._handle(), ctypes.byref(raw)))
        return Sysmon(raw.temperature_c, raw.vccint_v, raw.vccaux_v, raw.vccbram_v)

    def dma_write(self, addr: int, data: bytes) -> None:
        buf = ctypes.create_string_buffer(data, len(data))
        self._check(self._lib_ref.as02_dma_write(self._handle(), addr, buf, len(data)))

    def dma_read(self, addr: int, length: int) -> bytes:
        buf = ctypes.create_string_buffer(length)
        self._check(self._lib_ref.as02_dma_read(self._handle(), addr, buf, length))
        return buf.raw


def dma_throughput(card: Card, length: int, rounds: int) -> tuple[float, float, bool]:
    """(host-to-card MB/s, card-to-host MB/s, data verified) for `rounds` transfers of `length` bytes."""
    data = os.urandom(length)
    t0 = time.perf_counter()
    for _ in range(rounds):
        card.dma_write(0, data)
    t1 = time.perf_counter()
    for _ in range(rounds):
        back = card.dma_read(0, length)
    t2 = time.perf_counter()
    total = length * rounds / 1e6
    return total / (t1 - t0), total / (t2 - t1), back == data
