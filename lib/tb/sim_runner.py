# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Shared helper to build and run a cocotb testbench with Verilator."""
from __future__ import annotations

import os
from pathlib import Path

from cocotb_tools.runner import get_runner

ROOT = Path(__file__).resolve().parents[2]


def run(toplevel: str, sources: list[Path], test_module: str, test_dir: Path,
        parameters: dict[str, object] | None = None) -> None:
    sim = os.environ.get("SIM", "verilator")
    suffix = "".join(f"_{k}{v}" for k, v in sorted((parameters or {}).items()))
    build_dir = ROOT / "build" / "sim" / f"{toplevel}{suffix}_{sim}"
    runner = get_runner(sim)
    build_args = ["--timing", "-Wno-fatal", str(ROOT / "lib" / "lint" / "verilator.vlt")] if sim == "verilator" else []
    runner.build(sources=[str(s) for s in sources], hdl_toplevel=toplevel, build_dir=build_dir,
                 parameters=parameters or {}, build_args=build_args, always=True, waves=False)
    runner.test(hdl_toplevel=toplevel, test_module=test_module, test_dir=test_dir, build_dir=build_dir)
