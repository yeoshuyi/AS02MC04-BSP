# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests for scripts/check_links.py."""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import check_links


def test_slug_matches_github() -> None:
    assert check_links.slug("Speed grade: -1 or -2?") == "speed-grade--1-or--2"
    assert check_links.slug("`foreach` in an XDC file") == "foreach-in-an-xdc-file"
    assert check_links.slug('"BUFG_GT I pin" (DRC REQP-1849)') == "bufg_gt-i-pin-drc-reqp-1849"
    assert check_links.slug("_Emphasis_ here") == "emphasis-here"
    assert check_links.slug('"Protocol \'AXI4-Lite\' does not support bursts"') == "protocol-axi4-lite-does-not-support-bursts"


def test_detects_missing_file_and_anchor(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setattr(check_links, "ROOT", tmp_path)
    (tmp_path / "b.md").write_text("# Title\n## Same\n## Same\n")
    doc = tmp_path / "a.md"
    doc.write_text("[ok](b.md#same-1) [web](https://example.com) [bad](c.md) [anchor](b.md#nope)\n"
                   "`[in code](missing.md)`\n")
    errors = check_links.check(doc)
    assert errors == ["a.md: missing c.md", "a.md: no heading for #nope in b.md"]
