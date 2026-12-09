# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Headless test of the GUI against the mock card (run under xvfb-run when there is no display)."""
from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "as02gui"))

tk = pytest.importorskip("tkinter")

import as02gui
from as02dma import As02Error, Card


@pytest.fixture
def app():
    if not os.environ.get("DISPLAY"):
        pytest.skip("no display; run under xvfb-run")
    root = tk.Tk()
    card = Card.open(mock=True)
    window = as02gui.App(root, card)
    root.update()
    yield window
    root.destroy()
    card.close()


def test_shows_identity_and_sensors(app: as02gui.App) -> None:
    f = {k: v.get() for k, v in app.fields.items()}
    assert f["Identity"] == "AS02 / pcie_dma"
    assert f["Link"] == "up"
    assert f["Temperature"] == "40.0 °C"
    assert f["VCCINT"] == "0.850 V"
    assert app.status.get() == ""


def test_led_checkboxes_write_the_register(app: as02gui.App) -> None:
    app.led_vars[0].set(True)
    app.led_vars[2].set(True)
    app.write_leds()
    assert app.card.read32(Card.REG_LED) == 0b0101


def test_dma_button_reports_throughput(app: as02gui.App) -> None:
    app.size.set("64 KiB")
    app.run_dma()
    result = app.dma_result.get()
    assert result.startswith("to card ") and result.endswith("data OK"), result


def test_cli_reports_missing_card(capsys) -> None:
    assert as02gui.main(["--device", "0000:ff:1f.7"]) == 1
    assert "vfio-pci" in capsys.readouterr().err


def test_errors_stay_visible_while_sensors_refresh(monkeypatch: pytest.MonkeyPatch) -> None:
    """An unreadable LED register must not abort start-up, and its message must survive the refresh."""
    if not os.environ.get("DISPLAY"):
        pytest.skip("no display; run under xvfb-run")
    root = tk.Tk()
    card = Card.open(mock=True)
    read32 = card.read32

    def failing_led_read(addr: int) -> int:
        if addr == Card.REG_LED:
            raise As02Error(5, "bus error")
        return read32(addr)

    monkeypatch.setattr(card, "read32", failing_led_read)
    try:
        window = as02gui.App(root, card)
        window.refresh_sensors()
        root.update()
        assert "LEDs: " in window.status.get()
        assert window.fields["Temperature"].get() == "40.0 °C"
    finally:
        root.destroy()
        card.close()
