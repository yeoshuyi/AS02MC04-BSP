#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Send or receive the AS02MC04 Ethernet test frames on a Linux network interface.

The frames match bsp_eth_pkt_gen / bsp_eth_pkt_check (lib/rtl): broadcast destination, EtherType
0x88B5, then {word index, sequence number} pairs. Use it with a NIC cabled to an SFP cage:

    sudo scripts/eth_frames.py recv ens16f0 --seconds 5       # count and check frames from the FPGA
    sudo scripts/eth_frames.py send ens16f0 --count 100000    # frames for the FPGA checker

Needs CAP_NET_RAW (root). Linux only (AF_PACKET).
"""
from __future__ import annotations

import argparse
import socket
import struct
import sys
import time

ETHERTYPE = 0x88B5
BROADCAST = b"\xff" * 6


def build_frame(seq: int, length: int, src_mac: bytes) -> bytes:
    """Test frame of `length` bytes (60..9000, FCS excluded; the NIC appends the FCS)."""
    if not 60 <= length <= 9000:
        raise ValueError("length must be 60..9000")
    data = bytearray(BROADCAST + src_mac + struct.pack(">H", ETHERTYPE) + b"\x00\x00")
    word = 2
    while len(data) < length:
        data += struct.pack("<II", word, seq & 0xFFFFFFFF)
        word += 1
    return bytes(data[:length])


def parse_frame(frame: bytes) -> int | None:
    """Sequence number of a valid test frame, or None if the frame is not one."""
    if len(frame) < 24 or frame[:6] != BROADCAST or frame[12:14] != struct.pack(">H", ETHERTYPE):
        return None
    seq = struct.unpack_from("<I", frame, 20)[0]
    src = frame[6:12]
    return seq if frame == build_frame(seq, len(frame), src) else None


class Stats:
    def __init__(self) -> None:
        self.good = self.bad = self.lost = 0
        self.last_seq: int | None = None

    def add(self, frame: bytes) -> None:
        seq = parse_frame(frame)
        if seq is None:
            self.bad += 1
            return
        if self.last_seq is not None and seq != (self.last_seq + 1) & 0xFFFFFFFF:
            self.lost += (seq - self.last_seq - 1) & 0xFFFFFFFF
        self.last_seq = seq
        self.good += 1


def open_socket(interface: str) -> socket.socket:
    sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(ETHERTYPE))
    sock.bind((interface, ETHERTYPE))
    return sock


def cmd_send(args: argparse.Namespace) -> int:
    sock = open_socket(args.interface)
    src = sock.getsockname()[4][:6]
    t0 = time.monotonic()
    for seq in range(args.count):
        sock.send(build_frame(seq, args.length, src))
    dt = time.monotonic() - t0
    print(f"sent {args.count} frames of {args.length} bytes in {dt:.2f} s")
    return 0


def cmd_recv(args: argparse.Namespace) -> int:
    sock = open_socket(args.interface)
    sock.settimeout(0.2)
    stats = Stats()
    end = time.monotonic() + args.seconds
    while time.monotonic() < end:
        try:
            stats.add(sock.recv(9100))
        except TimeoutError:
            continue
    print(f"good={stats.good} bad={stats.bad} lost={stats.lost}")
    return 0 if stats.good > 0 and stats.bad == 0 else 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)
    send = sub.add_parser("send", help="send test frames")
    send.add_argument("interface")
    send.add_argument("--count", type=int, default=10000)
    send.add_argument("--length", type=int, default=1514)
    send.set_defaults(func=cmd_send)
    recv = sub.add_parser("recv", help="receive and check test frames")
    recv.add_argument("interface")
    recv.add_argument("--seconds", type=float, default=5.0)
    recv.set_defaults(func=cmd_recv)
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
