#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Small desktop GUI for the AS02MC04 pcie_dma example, over the kernel-bypass driver (sw/as02dma).

    sw/as02gui/as02gui.py                       # first card bound to vfio-pci
    sw/as02gui/as02gui.py --device 0000:01:00.0
    sw/as02gui/as02gui.py --mock                # in-memory model of the card, no hardware

Shows identity and link, live temperature and supplies, the four user LEDs, and runs a DMA throughput test.
Needs Python 3 with Tk (Debian/Ubuntu: python3-tk) and libas02dma (`make -C sw/as02dma`).
"""
from __future__ import annotations

import argparse
import os
import sys
import time
import tkinter as tk
from pathlib import Path
from tkinter import ttk

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "as02dma" / "python"))

from as02dma import As02Error, Card

REFRESH_MS = 1000
TEMP_LIMIT_C = 85.0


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


class App(ttk.Frame):
    def __init__(self, root: tk.Tk, card: Card) -> None:
        super().__init__(root, padding=12)
        self.card = card
        self.root = root
        root.title(f"AS02MC04 – {card.name}")
        self.grid(sticky="nsew")

        self.fields: dict[str, tk.StringVar] = {}
        info = ttk.LabelFrame(self, text="Card", padding=8)
        info.grid(row=0, column=0, sticky="nsew", padx=(0, 8))
        for row, key in enumerate(("Device", "Identity", "Version", "Link")):
            self._field(info, row, key)

        sensors = ttk.LabelFrame(self, text="SYSMON", padding=8)
        sensors.grid(row=0, column=1, sticky="nsew")
        for row, key in enumerate(("Temperature", "VCCINT", "VCCAUX", "VCCBRAM")):
            self._field(sensors, row, key)

        leds = ttk.LabelFrame(self, text="User LEDs", padding=8)
        leds.grid(row=1, column=0, sticky="nsew", padx=(0, 8), pady=(8, 0))
        self.led_vars = [tk.BooleanVar() for _ in range(4)]
        for i, var in enumerate(self.led_vars):
            ttk.Checkbutton(leds, text=f"LED {i}", variable=var, command=self.write_leds).grid(row=0, column=i)

        dma = ttk.LabelFrame(self, text="DMA test", padding=8)
        dma.grid(row=1, column=1, sticky="nsew", pady=(8, 0))
        self.size = tk.StringVar(value="512 KiB")
        ttk.Combobox(dma, textvariable=self.size, values=["4 KiB", "64 KiB", "512 KiB"], width=8,
                     state="readonly").grid(row=0, column=0)
        self.run_button = ttk.Button(dma, text="Run", command=self.run_dma)
        self.run_button.grid(row=0, column=1, padx=8)
        self.dma_result = tk.StringVar(value="–")
        ttk.Label(dma, textvariable=self.dma_result).grid(row=1, column=0, columnspan=2, sticky="w", pady=(6, 0))

        self.status = tk.StringVar()
        self.problems: dict[str, str] = {}   # one message per source, so a refresh cannot hide another
        ttk.Label(self, textvariable=self.status, foreground="#a00").grid(row=2, column=0, columnspan=2, sticky="w",
                                                                         pady=(8, 0))
        self.refresh_identity()
        self.read_leds()
        self.refresh_sensors()

    def _field(self, parent: ttk.Frame, row: int, key: str) -> None:
        ttk.Label(parent, text=key).grid(row=row, column=0, sticky="w", padx=(0, 12))
        self.fields[key] = tk.StringVar(value="–")
        ttk.Label(parent, textvariable=self.fields[key], width=24).grid(row=row, column=1, sticky="w")

    def report(self, source: str, message: str = "") -> None:
        """Set (or with no message, clear) the status line entry of one source."""
        if message:
            self.problems[source] = message
        else:
            self.problems.pop(source, None)
        self.status.set("; ".join(self.problems.values()))

    def refresh_identity(self) -> None:
        c = self.card
        try:
            version = c.read32(Card.REG_VERSION)
            self.fields["Device"].set(c.name)
            self.fields["Identity"].set("AS02 / pcie_dma" if c.identity_ok() else "unexpected design")
            self.fields["Version"].set(f"{version >> 16}.{version & 0xFFFF}")
            self.report("Card")
        except As02Error as e:
            self.report("Card", f"Card: {e}")

    def refresh_sensors(self) -> None:
        try:
            status = self.card.read32(Card.REG_STATUS)
            s = self.card.sysmon()
            self.fields["Link"].set("up" if status & 1 else "down")
            self.fields["Temperature"].set(f"{s.temperature_c:.1f} °C")
            self.fields["VCCINT"].set(f"{s.vccint_v:.3f} V")
            self.fields["VCCAUX"].set(f"{s.vccaux_v:.3f} V")
            self.fields["VCCBRAM"].set(f"{s.vccbram_v:.3f} V")
            self.report("SYSMON", f"Temperature above {TEMP_LIMIT_C:.0f} °C" if s.temperature_c > TEMP_LIMIT_C else "")
        except As02Error as e:
            self.report("SYSMON", f"SYSMON: {e}")
        self.after(REFRESH_MS, self.refresh_sensors)

    def read_leds(self) -> None:
        try:
            value = self.card.read32(Card.REG_LED)
        except As02Error as e:
            self.report("LEDs", f"LEDs: {e}")
            return
        for i, var in enumerate(self.led_vars):
            var.set(bool(value >> i & 1))

    def write_leds(self) -> None:
        value = sum(int(var.get()) << i for i, var in enumerate(self.led_vars))
        try:
            self.card.write32(Card.REG_LED, value)
            self.report("LEDs")
        except As02Error as e:
            self.report("LEDs", f"LEDs: {e}")

    def run_dma(self) -> None:
        length = int(self.size.get().split()[0]) * 1024
        self.run_button.state(["disabled"])
        self.update_idletasks()
        try:
            h2c, c2h, ok = dma_throughput(self.card, length, rounds=16)
            self.dma_result.set(f"to card {h2c:.0f} MB/s, from card {c2h:.0f} MB/s, data {'OK' if ok else 'MISMATCH'}")
        except As02Error as e:
            self.dma_result.set(f"failed: {e}")
        finally:
            self.run_button.state(["!disabled"])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--device", help="PCI address, e.g. 0000:01:00.0 (default: first card)")
    parser.add_argument("--mock", action="store_true", help="use the in-memory model of the card")
    args = parser.parse_args(argv)
    try:
        card = Card.open(args.device, mock=args.mock)
    except As02Error as e:
        print(f"as02gui: {e}. Is the card bound to vfio-pci? See sw/as02dma/README.md", file=sys.stderr)
        return 1
    root = tk.Tk()
    root.columnconfigure(0, weight=1)
    App(root, card)
    try:
        root.mainloop()
    finally:
        card.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
