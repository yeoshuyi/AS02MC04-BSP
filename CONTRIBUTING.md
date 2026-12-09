<!-- SPDX-License-Identifier: MIT -->
# Contributing

Thanks for helping improve the AS02MC04 board support package. Bug reports from other boards are
especially valuable: there is no vendor documentation, so every measurement counts.

## Reporting a board finding

Open an issue with the **bug** template and include:

- the command you ran and its full output (`make device-info` is a good start)
- Vivado version and the JTAG cable you used
- for pin or voltage findings: how you measured it

## Making a change

1. Fork, then branch from `main` as `<type>/<issue>-<slug>`, e.g. `fix/30-sfp-los-polarity`.
2. Keep one logical change per commit, with [Conventional Commits](https://www.conventionalcommits.org/)
   messages: `type(scope): summary`, imperative, lower case, at most 72 characters. CI checks this.
3. Run the checks before opening a pull request:

   ```bash
   make lint     # Tcl syntax, generated board files, Markdown links, SPDX headers, Verilator -Wall
   make sim      # cocotb testbenches (setup: docs/dependencies.md)
   make test-sw  # host driver, tool and GUI against the mock card
   ruff check scripts tests lib/tb examples sw
   ```

4. If the change touches hardware behaviour, run the matching `make -C tests <name>` on a board and paste
   the output into the pull request. All hardware tests are non-destructive (JTAG volatile configuration).
5. Fill in the pull request template, including `Closes #N` and how you tested.

## Code conventions

- **HDL**: SystemVerilog, `default_nettype none`, `logic` and typed ports, AXI4 / AXI4-Lite / AXI4-Stream
  interfaces. Every library module in `lib/rtl` gets a cocotb testbench in `lib/tb`.
- **Constraints and pins**: edit `board/pinout.csv` and run `scripts/gen_board_files.py`. Never edit the
  generated XDC, board files or `docs/pinout.md` by hand.
- **Python**: type hints, `ruff` clean. **Tcl**: Vivado batch mode, non-project flow.
- **Comments** explain why, not what. No commented-out code, no TODOs without an issue number.
- Every source file starts with an SPDX header:
  `SPDX-License-Identifier: MIT` and `Copyright (c) <year> AS02MC04-BSP contributors`.

## Third-party code

Community projects listed in [ATTRIBUTION.md](ATTRIBUTION.md) are references only. Do not copy code from
them. Facts (pin numbers, observed behaviour) are fine, with a citation in `docs/sources.md`.

## Hardware safety

Read [docs/flashing.md](docs/flashing.md) before writing the flash, and keep a full backup of the factory
image. Do not enable SFP transmitters into an empty cage beyond loopback testing, and never write to SFP
module EEPROMs.

By contributing you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md) and that your contribution
is licensed under the MIT licence.
