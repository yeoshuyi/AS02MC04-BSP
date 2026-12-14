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
# tests/clocks.tcl widens every window by its 1000 ppm measurement margin.
MARGIN_PPM = 1000
PCIE_LO_PPM, PCIE_HI_PPM = -5300 - MARGIN_PPM, 300 + MARGIN_PPM


def tcl(script: str) -> str:
    result = subprocess.run(["tclsh"], input=f"source {{{HW_TCL}}}; {script}", capture_output=True, text=True,
                            check=True)
    # tclsh exits 0 even when a script read from stdin fails, so an empty answer is an error.
    assert result.stdout.strip(), result.stderr
    return result.stdout.strip()


def in_window(value: float, nominal: float, lo_ppm: float, hi_ppm: float) -> bool:
    return tcl(f"puts [bsp::freq_in_window {value} {nominal} {lo_ppm} {hi_ppm}]") == "1"


def test_clocks_tcl_uses_the_cem_window_plus_margin() -> None:
    assert tcl(f"puts [bsp::pcie_refclk_window {MARGIN_PPM}]").split() == [str(PCIE_LO_PPM), str(PCIE_HI_PPM)]


pytestmark = pytest.mark.skipif(shutil.which("tclsh") is None, reason="needs tclsh")


@pytest.mark.parametrize(("hz", "ok"), [
    (100.000e6, True),
    (99.769e6, True),      # measured in a host slot with spread spectrum on: the 1 s average is ~0.25 % low
    (99.370e6, True),      # lowest allowed: -5300 ppm - margin
    (99.36999e6, False),
    (100.130e6, True),     # highest allowed: +300 ppm + margin
    (100.13001e6, False),
    (0, False),            # no REFCLK
])
def test_pcie_refclk_window(hz: float, ok: bool) -> None:
    assert in_window(hz, 100e6, PCIE_LO_PPM, PCIE_HI_PPM) is ok


def test_symmetric_window() -> None:
    assert in_window(156.25e6 * (1 + 999e-6), 156.25e6, -1000, 1000)
    assert not in_window(156.25e6 * (1 + 1001e-6), 156.25e6, -1000, 1000)
    assert not in_window(156.25e6 * (1 - 1001e-6), 156.25e6, -1000, 1000)
