#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Syntax-check Tcl files without Vivado: every file must be a complete Tcl script (balanced braces/quotes)."""
import subprocess
import sys

CHECK = r"""
set f [open [lindex $argv 0]]; set src [read $f]; close $f
if {![info complete $src]} { puts "incomplete script (unbalanced braces/brackets/quotes)"; exit 1 }
"""


def main(paths: list[str]) -> int:
    bad = 0
    for path in paths:
        result = subprocess.run(["tclsh", "/dev/stdin", path], input=CHECK, text=True, capture_output=True, check=False)
        if result.returncode != 0:
            print(f"{path}: {result.stdout.strip() or result.stderr.strip()}")
            bad += 1
    print(f"lint-tcl: {len(paths)} file(s), {bad} error(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
