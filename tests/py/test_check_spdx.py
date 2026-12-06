# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for scripts/check_spdx.py."""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import check_spdx


def test_which_files_need_a_header() -> None:
    assert check_spdx.needs_header("lib/rtl/bsp_sync_bit.sv")
    assert check_spdx.needs_header("examples/blinky/Makefile")
    assert check_spdx.needs_header("board/pinout.csv")
    assert not check_spdx.needs_header("third_party/taxi/README.md")
    assert not check_spdx.needs_header("docs/evidence/m1_hw_scan.log")
    assert not check_spdx.needs_header("board/pinout.csv.license")
    assert not check_spdx.needs_header("LICENSE")


def test_header_or_sidecar(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setattr(check_spdx, "ROOT", tmp_path)
    (tmp_path / "a.sv").write_text("// SPDX-License-Identifier: MIT\nmodule a; endmodule\n")
    (tmp_path / "b.sv").write_text("module b; endmodule\n")
    (tmp_path / "c.csv").write_text("x,y\n")
    (tmp_path / "c.csv.license").write_text("SPDX-License-Identifier: MIT\n")
    assert check_spdx.main(["a.sv", "c.csv"]) == 0
    assert check_spdx.main(["a.sv", "b.sv"]) == 1
