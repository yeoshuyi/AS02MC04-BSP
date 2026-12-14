# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Library modules must refuse parameter values they do not support at elaboration, not build a
broken circuit. Each case is checked with Verilator: the bad value fails, the default passes."""
from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]

BAD_PARAMETERS = [
    ("bsp_axi4_ram", {"DATA_W": 24}, "DATA_W must be a power of two"),
    ("bsp_axi4_ram", {"BYTES": 4}, "BYTES must be a power of two"),
    ("bsp_axi4_ram", {"BYTES": 3000}, "BYTES must be a power of two"),
    ("bsp_axi4_ram", {"ADDR_W": 12}, "ADDR_W must cover BYTES"),
    ("bsp_axi4_ram", {"RAM_STYLE": '"distributed"'}, "RAM_STYLE must be"),
    ("bsp_axil_demux", {"SLAVES": 0}, "SLAVES must be at least 1"),
    ("bsp_axil_demux", {"WINDOW_W": 32}, "WINDOW_W must be"),
    ("bsp_axil_drp", {"TIMEOUT": 1}, "TIMEOUT must be at least 2"),
    ("bsp_axil_drp", {"ADDR_W": 8}, "ADDR_W must be at least DRP_ADDR_W + 2"),
    ("bsp_axil_i2c_reader", {"BUSES": 17}, "BUSES must be 1 to 16"),
    ("bsp_i2c_master", {"CLK_HZ": 1_000_000, "I2C_HZ": 400_000}, "CLK_HZ must be at least 4 * I2C_HZ"),
    ("bsp_i2c_master", {"STRETCH_US": 0}, "STRETCH_US must be at least 1"),
    ("bsp_freq_counter", {"GATE_CYCLES": 1}, "GATE_CYCLES must be at least 2"),
    ("bsp_crc32_word", {"DATA_W": 60}, "DATA_W must be a whole number of bytes"),
    ("bsp_baser_block_lock", {"BLOCKS": 3}, "BLOCKS must be 1, 2 or 4"),
    ("bsp_baser_scrambler", {"DATA_W": 96}, "DATA_W must be a multiple of 64"),
    ("bsp_baser_descrambler", {"DATA_W": 32}, "DATA_W must be a multiple of 64"),
    ("bsp_baser_tx_gearbox", {"DATA_W": 32}, "DATA_W must be a multiple of 64"),
    ("bsp_baser_rx_gearbox", {"DATA_W": 32}, "DATA_W must be a multiple of 64"),
    ("bsp_eth_mac_tx", {"DATA_W": 256}, "DATA_W must be 64 or 128"),
    ("bsp_eth_mac_rx", {"DATA_W": 32}, "DATA_W must be 64 or 128"),
    ("bsp_eth_pcs", {"DATA_W": 256}, "DATA_W must be 64 or 128"),
    ("bsp_eth_pkt_gen", {"DATA_W": 32}, "DATA_W must be 64 or 128"),
    ("bsp_eth_pkt_check", {"DATA_W": 256}, "DATA_W must be 64 or 128"),
]


def lint(top: str, parameters: dict[str, object]) -> subprocess.CompletedProcess[str]:
    cmd = ["verilator", "--lint-only", "-Wall", str(ROOT / "lib/lint/verilator.vlt"),
           "-y", str(ROOT / "lib/rtl"), str(ROOT / f"lib/rtl/{top}.sv"), "--top-module", top]
    cmd += [f"-G{name}={value}" for name, value in parameters.items()]
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


pytestmark = pytest.mark.skipif(shutil.which("verilator") is None, reason="needs verilator")


@pytest.mark.parametrize(("top", "parameters", "message"), BAD_PARAMETERS,
                         ids=[f"{t}-{'-'.join(f'{k}{v}' for k, v in p.items())}" for t, p, _ in BAD_PARAMETERS])
def test_unsupported_parameter_is_refused(top: str, parameters: dict[str, object], message: str) -> None:
    result = lint(top, parameters)
    assert result.returncode != 0 and message in result.stderr, result.stderr


@pytest.mark.parametrize("top", sorted({t for t, _, _ in BAD_PARAMETERS}))
def test_defaults_are_accepted(top: str) -> None:
    result = lint(top, {})
    assert result.returncode == 0, result.stderr
