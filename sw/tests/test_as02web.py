# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests of the web interface's HTTP API against the mock card."""
from __future__ import annotations

import gc
import json
import socket
import sys
import threading
import urllib.error
import urllib.request
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "as02web"))

import as02web
from as02dma import Card

TOKEN = "test-token"


class Client:
    def __init__(self, base: str) -> None:
        self.base = base

    def request(self, path: str, body: dict | None = None, token: str | None = TOKEN) -> tuple[int, Any]:
        headers = {"Content-Type": "application/json"}
        if token is not None:
            headers["X-Token"] = token
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                status, raw, kind = r.status, r.read().decode(), r.headers.get("Content-Type", "")
        except urllib.error.HTTPError as e:
            status, raw, kind = e.code, e.read().decode(), e.headers.get("Content-Type", "")
        return status, json.loads(raw) if kind.startswith("application/json") else raw


@pytest.fixture(autouse=True)
def collect_tk_garbage() -> None:
    # The GUI tests leave Tk variables in reference cycles. If a server thread ran the collection that
    # frees them, Tcl would be called off the main thread, which stalls the request or aborts the
    # process. Collect them here, on the main thread, before any server starts.
    gc.collect()


@pytest.fixture
def client() -> Iterator[Client]:
    card = Card.open(mock=True)
    server = as02web.make_server(card, "127.0.0.1", 0, TOKEN)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    yield Client(f"http://127.0.0.1:{server.server_address[1]}")
    server.shutdown()
    server.server_close()
    card.close()


def test_status_reports_identity_link_and_sensors(client: Client) -> None:
    code, s = client.request("/api/status")
    assert code == 200
    assert s["identity_ok"] is True
    assert s["version"] == "1.0"
    assert s["link_up"] is True
    # The mock returns the SYSMON codes for 40.0 °C, 0.850 V, 1.800 V and 0.850 V.
    assert s["sysmon"] == {"temperature_c": 40.0, "vccint_v": 0.85, "vccaux_v": 1.8, "vccbram_v": 0.85}


@pytest.mark.parametrize("token", [None, "", "wrong"])
def test_api_needs_the_token(client: Client, token: str | None) -> None:
    code, _ = client.request("/api/status", token=token)
    assert code == 403


def test_token_in_query_string_also_works(client: Client) -> None:
    code, s = client.request(f"/api/status?token={TOKEN}", token=None)
    assert code == 200 and s["link_up"] is True


def test_set_leds(client: Client) -> None:
    code, s = client.request("/api/leds", {"value": 5})
    assert code == 200 and s["leds"] == 5
    assert client.request("/api/status")[1]["leds"] == 5


@pytest.mark.parametrize("body", [{"value": 16}, {"value": -1}, {"value": "3"}, {}])
def test_bad_led_values_are_refused(client: Client, body: dict) -> None:
    code, _ = client.request("/api/leds", body)
    assert code == 400
    assert client.request("/api/status")[1]["leds"] == 0


def test_dma_test_moves_and_verifies_data(client: Client) -> None:
    code, r = client.request("/api/dma", {"bytes": 64 * 1024})
    assert code == 200
    assert r["verified"] is True
    assert r["to_card_mbps"] > 0 and r["from_card_mbps"] > 0


@pytest.mark.parametrize("size", [0, 512 * 1024 + 1])
def test_dma_size_outside_card_memory_is_refused(client: Client, size: int) -> None:
    assert client.request("/api/dma", {"bytes": size})[0] == 400


def test_card_errors_are_reported_not_raised() -> None:
    card = Card.open(mock=True)
    server = as02web.make_server(card, "127.0.0.1", 0, TOKEN)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    card.close()                         # every card call now raises As02Error
    try:
        code, body = Client(f"http://127.0.0.1:{server.server_address[1]}").request("/api/status")
        assert code == 503 and "error" in body
    finally:
        server.shutdown()
        server.server_close()


def test_page_is_served_with_the_token(client: Client) -> None:
    code, page = client.request(f"/?token={TOKEN}", token=None)
    assert code == 200
    assert isinstance(page, str) and "<title>AS02MC04</title>" in page
    assert client.request("/", token=None)[0] == 403


def test_main_parses_arguments_and_prints_the_url(capsys: pytest.CaptureFixture[str]) -> None:
    server = as02web.main(["--mock", "--port", "0", "--token", "abc"], serve=False)
    assert isinstance(server, as02web.Server)
    try:
        port = server.server_address[1]
        assert f"http://127.0.0.1:{port}/?token=abc" in capsys.readouterr().out
    finally:
        server.server_close()
        server.api.close()


def raw_post(base: str, path: str, length: str, body: bytes = b"") -> int:
    """POST with a hand-written Content-Length; returns the status, or 0 if none came within 3 s."""
    host, port = base.removeprefix("http://").split(":")
    with socket.create_connection((host, int(port)), timeout=3) as s:
        s.sendall(f"POST {path} HTTP/1.1\r\nHost: x\r\nX-Token: {TOKEN}\r\nContent-Length: {length}\r\n\r\n".encode()
                  + body)
        try:
            return int(s.recv(64).split()[1])
        except (TimeoutError, IndexError):
            return 0


@pytest.mark.parametrize("length", ["abc", "-1", "5000"])
def test_bad_content_length_is_refused(client: Client, length: str) -> None:
    assert raw_post(client.base, "/api/leds", length, b'{"value": 1}') == 400
    assert client.request("/api/status")[1]["leds"] == 0


@pytest.mark.parametrize("path, body", [("/api/leds", {"value": 3}), ("/api/dma", {"bytes": 4096})])
@pytest.mark.parametrize("token", [None, "wrong"])
def test_hardware_writes_need_the_token(client: Client, path: str, body: dict, token: str | None) -> None:
    assert client.request(path, body, token=token)[0] == 403
    assert client.request("/api/status")[1]["leds"] == 0


@pytest.mark.parametrize("data", [b"not json", b"[1, 2]"])
def test_body_must_be_a_json_object(client: Client, data: bytes) -> None:
    assert raw_post(client.base, "/api/leds", str(len(data)), data) == 400


@pytest.mark.parametrize("body", [None, {}])
def test_unknown_path_is_404(client: Client, body: dict | None) -> None:
    assert client.request("/api/nothing", body)[0] == 404
