#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Check that every tracked source file carries an SPDX licence identifier.

A file that cannot hold a comment (e.g. CSV) is covered by a REUSE-style `<file>.license` sidecar.
Generated IP, third-party code and binary evidence are exempt.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CHECKED = {".sv", ".v", ".py", ".tcl", ".xdc", ".md", ".mk", ".yml", ".yaml", ".csv", ".xml", ".vlt", ".mjs", ".sh", ".c", ".h"}
CHECKED_NAMES = {"Makefile"}
EXEMPT_PREFIXES = ("third_party/", "docs/evidence/")
EXEMPT_NAMES = {"LICENSE"}


def needs_header(path: str) -> bool:
    p = Path(path)
    if path.startswith(EXEMPT_PREFIXES) or p.name in EXEMPT_NAMES or p.suffix == ".license":
        return False
    return p.suffix in CHECKED or p.name in CHECKED_NAMES


def has_spdx(path: Path) -> bool:
    sidecar = path.with_name(path.name + ".license")
    for candidate in (path, sidecar):
        if candidate.exists() and "SPDX-License-Identifier:" in candidate.read_text(errors="replace")[:2048]:
            return True
    return False


def main(argv: list[str]) -> int:
    files = argv or subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True,
                                   check=True).stdout.split()
    missing = [f for f in files if needs_header(f) and not has_spdx(ROOT / f)]
    for f in missing:
        print(f"{f}: no SPDX-License-Identifier")
    print(f"lint-spdx: {sum(needs_header(f) for f in files)} file(s), {len(missing)} missing")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
