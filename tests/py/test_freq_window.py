# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for bsp::freq_in_window (scripts/tcl/as02mc04_hw.tcl), run in plain tclsh."""
from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

import pytest

HW_TCL = Path(__file__).resolve().parents[2] / "scripts" / "tcl" / "as02mc04_hw.tcl"
# PCIe CEM reference clock: 100 MHz +/-300 ppm, plus spread-spectrum down-spread of up to 0.5 %.
PCIE_LO_PPM, PCIE_HI_PPM = -5300, 300


def in_window(value: float, nominal: float, lo_ppm: float, hi_ppm: float) -> bool:
    script = f"source {{{HW_TCL}}}; puts [bsp::freq_in_window {value} {nominal} {lo_ppm} {hi_ppm}]"
    result = subprocess.run(["tclsh"], input=script, capture_output=True, text=True, check=True)
    # tclsh exits 0 even when a script read from stdin fails, so anything but 0/1 is an error.
    assert result.stdout.strip() in ("0", "1"), result.stderr
    return result.stdout.strip() == "1"


pytestmark = pytest.mark.skipif(shutil.which("tclsh") is None, reason="needs tclsh")


@pytest.mark.parametrize(("hz", "ok"), [
    (100.000e6, True),
    (99.769e6, True),      # measured in a host slot with spread spectrum on: the 1 s average is ~0.25 % low
    (99.470e6, True),      # lowest allowed: -5300 ppm
    (99.460e6, False),
    (100.030e6, True),     # highest allowed: +300 ppm
    (100.040e6, False),
    (0, False),            # no REFCLK
])
def test_pcie_refclk_window(hz: float, ok: bool) -> None:
    assert in_window(hz, 100e6, PCIE_LO_PPM, PCIE_HI_PPM) is ok


def test_symmetric_window() -> None:
    assert in_window(156.25e6 * (1 + 999e-6), 156.25e6, -1000, 1000)
    assert not in_window(156.25e6 * (1 + 1001e-6), 156.25e6, -1000, 1000)
    assert not in_window(156.25e6 * (1 - 1001e-6), 156.25e6, -1000, 1000)
