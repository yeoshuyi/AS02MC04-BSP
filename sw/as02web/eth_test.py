# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Ethernet port tests of the pcie_dma example (design version 1.1 and later), without any HTTP code.

The design has two 10GBASE-R test ports on the SFP cages: a frame generator and a frame checker per port,
with counters in BAR 0 at ETH_BASE. A port can be tested against itself (transceiver near-end loopback) or
against a NIC of the host cabled to the cage. The callers hold the card lock for the whole test.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from collections.abc import Callable, Iterator
from contextlib import ExitStack, contextmanager
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "as02dma" / "python"))
sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent / "scripts"))

import eth_frames
from as02dma import Card

NET_SYSFS = Path("/sys/class/net")
IPV6_CONF = Path("/proc/sys/net/ipv6/conf")

VERSION_WITH_ETHERNET = 0x00010001
PORTS = 2
FRAME_LEN_MIN, FRAME_LEN_MAX = 60, 9000
# Bytes on the wire besides the frame: FCS, preamble with start delimiter, minimum inter-frame gap.
WIRE_OVERHEAD = 4 + 8 + 12
ETH_HEADER = 14   # bytes of a frame that the MTU does not count
NIC_ERRORS = ("rx_crc_errors", "rx_errors", "rx_length_errors", "rx_over_errors", "rx_fifo_errors", "rx_frame_errors")

REG_CTRL, REG_FRAME_LEN, REG_STATUS = 0x10, 0x14, 0x18
REG_TX_FRAMES, REG_RX_OK, REG_RX_BAD, REG_RX_SEQ_ERR = 0x20, 0x24, 0x28, 0x2C
COUNTER_STRIDE = 0x10
CTRL_GENERATORS = 0x3
CTRL_POLARITY_BIT = {"tx": 12, "rx": 14}
LOOPBACK_SHIFT = (4, 8)
LOOPBACK_MODES = {"off": 0, "near-end": 2, "far-end": 4}

POLL_S = 0.1
SETTLE_AFTER_GENERATOR_S = 0.05
SETTLE_AFTER_FRAMES_S = 0.1


class BadRequest(ValueError):
    pass


class NoEthernet(RuntimeError):
    pass


def has_ethernet(version: int) -> bool:
    return version >= VERSION_WITH_ETHERNET


def decode_loopback(field: int) -> str:
    return next((name for name, value in LOOPBACK_MODES.items() if value == field), "other")


def line_rate_gbps(frames: int, frame_len: int, seconds: float) -> float:
    return frames * (frame_len + WIRE_OVERHEAD) * 8 / seconds / 1e9


def loopback_passes(tx: int, rx_ok: int, rx_bad: int, rx_seq_err: int, lock_lost: bool) -> bool:
    # The checker keeps the sequence number of the last good frame it saw, which may come from another
    # sender (a host NIC), so the first frame of a run can cost one sequence error. rx_ok == tx still
    # catches any lost frame.
    return tx > 0 and rx_ok == tx and rx_bad == 0 and rx_seq_err <= 1 and not lock_lost


def nic_uncounted(tx: int, nic: dict[str, int]) -> int:
    """Frames the NIC neither received nor counted as missed. An X520 in a virtual machine loses some of
    the 14.2 M frames/s of minimum-size traffic this way, with no error counted."""
    return tx - nic["rx_packets"] - nic["rx_missed_errors"]


def fpga_to_nic_passes(tx: int, nic: dict[str, int]) -> bool:
    # The NIC counts a frame it received even when the host then drops it, so received plus missed must add up.
    return tx > 0 and all(nic[e] == 0 for e in NIC_ERRORS) and nic_uncounted(tx, nic) == 0


def nic_to_fpga_passes(count: int, rx_ok: int, rx_bad: int, rx_seq_err: int) -> bool:
    # The checker resyncs to the first good frame, so a new sender may cost one sequence error.
    return rx_ok == count and rx_bad == 0 and rx_seq_err <= 1


def counter_delta(after: dict[str, int], before: dict[str, int]) -> dict[str, int]:
    # The card's counters are free-running 32-bit; a NIC's 64-bit counters never move by 2**32 in one test.
    return {k: (after[k] - before[k]) & 0xFFFFFFFF for k in after}


def interfaces_in_use() -> set[str]:
    """Interfaces that carry an IPv4 or non-link-local IPv6 address, or belong to a bridge or bond.
    A test on one of those would flood its network with broadcast frames."""
    try:
        out = subprocess.run(["ip", "-j", "addr", "show"], capture_output=True, text=True, check=True).stdout
    except subprocess.CalledProcessError as e:
        raise OSError(f"ip addr show failed: {e.stderr.strip()}") from e
    used = set()
    for iface in json.loads(out):
        addrs = iface.get("addr_info", [])
        if "master" in iface or any(a.get("family") == "inet" or
                                    (a.get("family") == "inet6" and a.get("scope") != "link") for a in addrs):
            used.add(iface["ifname"])
    return used


def physical_nics(root: Path = NET_SYSFS, exclude_pci: str | None = None,
                  in_use: Callable[[], set[str]] | None = None) -> list[str]:
    """Interfaces the peer test may use: backed by a bus device, not the card itself, and not carrying
    host traffic (see interfaces_in_use), also not through a VLAN or macvlan stacked on them (upper_*)."""
    busy = (in_use or interfaces_in_use)()
    names = []
    for entry in sorted(root.iterdir()):
        device = entry / "device"
        if (device.is_symlink() and os.path.basename(os.readlink(device)) != exclude_pci
                and entry.name not in busy and not any(entry.glob("upper_*"))):
            names.append(entry.name)
    return names


class Nic:
    """One host network interface, through sysfs. Everything else the tests need is a method here so a
    fake can stand in for it."""

    STAT_FILES = ("rx_packets", "rx_missed_errors", "rx_dropped", *NIC_ERRORS)

    def __init__(self, name: str, sysfs: Path = NET_SYSFS, ipv6_conf: Path = IPV6_CONF) -> None:
        self.name = name
        self.dir = sysfs / name
        self.ipv6_file = ipv6_conf / name / "disable_ipv6"

    @classmethod
    def open(cls, name: str, sysfs: Path = NET_SYSFS, ipv6_conf: Path = IPV6_CONF,
             exclude_pci: str | None = None, in_use: Callable[[], set[str]] | None = None) -> Nic:
        # Only names that the candidate list holds: a name with a slash or dots cannot reach another path.
        if name not in physical_nics(sysfs, exclude_pci, in_use):
            raise BadRequest(f"unknown network interface {name!r}")
        return cls(name, sysfs, ipv6_conf)

    def _text(self, name: str) -> str:
        return (self.dir / name).read_text().strip()

    def address(self) -> bytes:
        return bytes.fromhex(self._text("address").replace(":", ""))

    def carrier(self) -> bool:
        try:
            return self._text("carrier") == "1"
        except OSError:
            return False   # the kernel refuses to read it while the interface is down

    def is_up(self) -> bool:
        return bool(int(self._text("flags"), 16) & 1)   # IFF_UP, the administrative state

    def _ip_link_set(self, *args: str) -> None:
        result = subprocess.run(["ip", "link", "set", "dev", self.name, *args], capture_output=True, text=True,
                                check=False)
        if result.returncode:
            raise OSError(f"ip link set {self.name} {' '.join(args)} failed: {result.stderr.strip()}")

    def set_up(self, up: bool) -> None:
        self._ip_link_set("up" if up else "down")

    def mtu(self) -> int:
        return int(self._text("mtu"))

    def set_mtu(self, mtu: int) -> None:
        self._ip_link_set("mtu", str(mtu))

    def ipv6_disabled(self) -> bool | None:
        """None when the kernel has no IPv6 setting for the interface."""
        try:
            return self.ipv6_file.read_text().strip() == "1"
        except OSError:
            return None

    def set_ipv6_disabled(self, disabled: bool) -> None:
        self.ipv6_file.write_text("1" if disabled else "0")

    def stats(self) -> dict[str, int]:
        return {name: int((self.dir / "statistics" / name).read_text()) for name in self.STAT_FILES}

    def send_frames(self, count: int, length: int) -> None:
        src = self.address()
        sock = eth_frames.open_socket(self.name)
        try:
            for seq in range(count):
                sock.send(eth_frames.build_frame(seq, length, src))
        finally:
            sock.close()


def check_port(port: int) -> None:
    if port not in range(PORTS):
        raise BadRequest(f"port must be 0 or {PORTS - 1}")


def check_frame_len(frame_len: int) -> None:
    if not FRAME_LEN_MIN <= frame_len <= FRAME_LEN_MAX:
        raise BadRequest(f"frame_len must be from {FRAME_LEN_MIN} to {FRAME_LEN_MAX}")


class EthPorts:
    """Status, configuration and tests of the two Ethernet ports."""

    def __init__(self, card: Card, open_nic: Callable[[str], Nic] = Nic.open) -> None:
        self.card = card
        self.open_nic = open_nic
        self.lock_wait_s = 1.0   # block lock after switching to loopback
        self.peer_wait_s = 5.0   # block lock and carrier with a host NIC

    def _read(self, offset: int) -> int:
        return self.card.read32(Card.ETH_BASE + offset)

    def _write(self, offset: int, value: int) -> None:
        self.card.write32(Card.ETH_BASE + offset, value)

    def present(self) -> bool:
        return has_ethernet(self.card.read32(Card.REG_VERSION))

    def _require(self) -> None:
        if not self.present():
            raise NoEthernet("this design has no Ethernet ports")

    def _counters(self, port: int) -> dict[str, int]:
        base = COUNTER_STRIDE * port
        return {"tx_frames": self._read(REG_TX_FRAMES + base), "rx_ok": self._read(REG_RX_OK + base),
                "rx_bad": self._read(REG_RX_BAD + base), "rx_seq_err": self._read(REG_RX_SEQ_ERR + base)}

    def _block_lock(self, port: int) -> bool:
        return bool(self._read(REG_STATUS) >> (4 + port) & 1)

    def status(self) -> dict:
        if not self.present():
            return {"present": False, "ports": []}
        status, ctrl = self._read(REG_STATUS), self._read(REG_CTRL)
        ports = []
        for p in range(PORTS):
            ports.append({
                "port": p,
                "module_present": not status >> (12 + p) & 1,
                "los": bool(status >> (14 + p) & 1),
                "tx_fault": bool(status >> (16 + p) & 1),
                "power_good": bool(status >> (8 + p) & 1),
                "block_lock": bool(status >> (4 + p) & 1),
                "loopback": decode_loopback(ctrl >> LOOPBACK_SHIFT[p] & 7),
                "tx_polarity_inverted": bool(ctrl >> (CTRL_POLARITY_BIT["tx"] + p) & 1),
                "rx_polarity_inverted": bool(ctrl >> (CTRL_POLARITY_BIT["rx"] + p) & 1),
                "generator": bool(ctrl >> p & 1),
                **self._counters(p),
            })
        return {"present": True, "qpll_lock": bool(status & 1), "tx_reset_done": bool(status >> 1 & 1),
                "rx_reset_done": bool(status >> 2 & 1), "frame_len": self._read(REG_FRAME_LEN) & 0x3FFF,
                "ports": ports}

    @staticmethod
    def _with_port_ctrl(ctrl: int, port: int, loopback: int | None = None, tx_inv: bool | None = None,
                        rx_inv: bool | None = None) -> int:
        if loopback is not None:
            ctrl = ctrl & ~(7 << LOOPBACK_SHIFT[port]) | loopback << LOOPBACK_SHIFT[port]
        for kind, inv in (("tx", tx_inv), ("rx", rx_inv)):
            if inv is not None:
                bit = 1 << (CTRL_POLARITY_BIT[kind] + port)
                ctrl = ctrl | bit if inv else ctrl & ~bit
        return ctrl

    def configure(self, port: int, loopback: str, tx_inv: bool, rx_inv: bool) -> dict:
        self._require()
        check_port(port)
        if loopback not in LOOPBACK_MODES:
            raise BadRequest(f"loopback must be one of {', '.join(LOOPBACK_MODES)}")
        ctrl = self._read(REG_CTRL)
        if ctrl & CTRL_GENERATORS:
            raise BadRequest("a frame generator is running")
        self._write(REG_CTRL, self._with_port_ctrl(ctrl, port, LOOPBACK_MODES[loopback], tx_inv, rx_inv))
        return self.status()

    @contextmanager
    def _card_state(self, port: int, frame_len: int, loopback: int) -> Iterator[int]:
        """Generators off, the frame length set and the port in the given loopback mode; the previous
        control and frame length registers come back afterwards. Yields the control value written."""
        saved_ctrl, saved_len = self._read(REG_CTRL), self._read(REG_FRAME_LEN)
        try:
            idle = saved_ctrl & ~CTRL_GENERATORS
            self._write(REG_CTRL, idle)
            self._write(REG_FRAME_LEN, frame_len)
            ctrl = self._with_port_ctrl(idle, port, loopback)
            self._write(REG_CTRL, ctrl)
            yield ctrl
        finally:
            # The frame length may change only while the generators are off.
            self._write(REG_CTRL, saved_ctrl & ~CTRL_GENERATORS)
            self._write(REG_FRAME_LEN, saved_len)
            self._write(REG_CTRL, saved_ctrl)

    def _wait(self, ready: Callable[[], bool], timeout_s: float) -> bool:
        end = time.monotonic() + timeout_s
        while not ready():
            if time.monotonic() >= end:
                return False
            time.sleep(0.01)
        return True

    def _generate(self, port: int, ctrl: int, seconds: float) -> tuple[bool, float]:
        """Run the port's generator; returns whether block lock dropped meanwhile and the time it ran."""
        start = time.monotonic()
        end = start + seconds
        self._write(REG_CTRL, ctrl | 1 << port)
        lock_lost = False
        try:
            while True:
                lock_lost |= not self._block_lock(port)
                remaining = end - time.monotonic()
                if remaining <= 0:
                    break
                time.sleep(min(POLL_S, remaining))
        finally:
            self._write(REG_CTRL, ctrl)
        elapsed = time.monotonic() - start
        time.sleep(SETTLE_AFTER_GENERATOR_S)   # frames still in flight
        return lock_lost, elapsed

    def loopback_test(self, port: int, seconds: int, frame_len: int) -> dict:
        self._require()
        check_port(port)
        check_frame_len(frame_len)
        with self._card_state(port, frame_len, LOOPBACK_MODES["near-end"]) as ctrl:
            if not self._wait(lambda: self._block_lock(port), self.lock_wait_s):
                return {"pass": False, "message": f"no block lock in near-end loopback within {self.lock_wait_s:g} s"}
            before = self._counters(port)
            lock_lost, elapsed = self._generate(port, ctrl, seconds)
            d = counter_delta(self._counters(port), before)
        return {"pass": loopback_passes(d["tx_frames"], d["rx_ok"], d["rx_bad"], d["rx_seq_err"], lock_lost),
                **d, "block_lock_lost": lock_lost, "seconds": seconds, "frame_len": frame_len,
                "gbps": round(line_rate_gbps(d["tx_frames"], frame_len, elapsed), 3)}

    @contextmanager
    def _nic_state(self, nic: Nic, frame_len: int) -> Iterator[None]:
        """The NIC up, without IPv6 so nothing but test frames reaches the checker, and with an MTU that
        fits the test frames. Undone afterwards."""
        was_up, ipv6_off, mtu = nic.is_up(), nic.ipv6_disabled(), nic.mtu()
        # Each change registers its own undo, so one failing restore does not skip the others.
        with ExitStack() as undo:
            if ipv6_off is False:
                nic.set_ipv6_disabled(True)
                undo.callback(nic.set_ipv6_disabled, False)
            if mtu < frame_len - ETH_HEADER:
                nic.set_mtu(frame_len - ETH_HEADER)
                undo.callback(nic.set_mtu, mtu)
            if not was_up:
                nic.set_up(True)
                undo.callback(nic.set_up, False)
            yield

    def peer_test(self, port: int, interface: str, seconds: int, frame_len: int, count: int) -> dict:
        self._require()
        check_port(port)
        check_frame_len(frame_len)
        nic = self.open_nic(interface)
        with self._nic_state(nic, frame_len), self._card_state(port, frame_len, LOOPBACK_MODES["off"]) as ctrl:
            if not self._wait(lambda: self._block_lock(port) and nic.carrier(), self.peer_wait_s):
                return {"pass": False, "message": f"no link within {self.peer_wait_s:g} s: FPGA block lock "
                        f"{'yes' if self._block_lock(port) else 'no'}, {interface} carrier "
                        f"{'yes' if nic.carrier() else 'no'}"}
            to_nic = self._fpga_to_nic(port, ctrl, nic, seconds)
            to_fpga = self._nic_to_fpga(port, nic, frame_len, count)
        return {"pass": to_nic["pass"] and to_fpga["pass"], "port": port, "interface": interface,
                "seconds": seconds, "frame_len": frame_len, "count": count,
                "fpga_to_nic": to_nic, "nic_to_fpga": to_fpga}

    def _fpga_to_nic(self, port: int, ctrl: int, nic: Nic, seconds: int) -> dict:
        nic_before, card_before = nic.stats(), self._counters(port)
        lock_lost, _ = self._generate(port, ctrl, seconds)
        time.sleep(SETTLE_AFTER_FRAMES_S)
        tx = counter_delta(self._counters(port), card_before)["tx_frames"]
        seen = counter_delta(nic.stats(), nic_before)
        result = {"pass": fpga_to_nic_passes(tx, seen) and not lock_lost, "tx_frames": tx,
                  "block_lock_lost": lock_lost, "nic_uncounted": nic_uncounted(tx, seen),
                  **{"nic_" + k: v for k, v in seen.items()}}
        if result["nic_uncounted"] and not any(seen[e] for e in NIC_ERRORS):
            result["message"] = (f"the NIC lost {result['nic_uncounted']} frames without counting them or any "
                                 "error: it cannot keep up at this frame rate, so this run does not test the link")
        return result

    def _nic_to_fpga(self, port: int, nic: Nic, frame_len: int, count: int) -> dict:
        before = self._counters(port)
        nic.send_frames(count, frame_len)
        time.sleep(SETTLE_AFTER_FRAMES_S)
        d = counter_delta(self._counters(port), before)
        return {"pass": nic_to_fpga_passes(count, d["rx_ok"], d["rx_bad"], d["rx_seq_err"]), "sent": count,
                "rx_ok": d["rx_ok"], "rx_bad": d["rx_bad"], "rx_seq_err": d["rx_seq_err"]}
