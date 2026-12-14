#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Web interface for the AS02MC04 pcie_dma example, for machines without a display.

    sw/as02web/as02web.py --mock                          # in-memory model of the card, http://127.0.0.1:8402
    sudo sw/as02web/as02web.py --host 100.64.0.1          # first card bound to vfio-pci, on a VPN address

Same functions as the desktop GUI (sw/as02gui): identity and link, live temperature and supplies, the four
user LEDs and a DMA throughput test. Only the Python standard library and libas02dma are needed.
"""
from __future__ import annotations

import argparse
import hmac
import json
import secrets
import sys
import threading
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "as02dma" / "python"))

from as02dma import As02Error, Card, dma_throughput

DMA_ROUNDS = 16
MAX_BODY = 4096
TEMP_LIMIT_C = 85.0

PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>AS02MC04</title>
<style>
  body { font: 15px system-ui, sans-serif; margin: 2rem auto; max-width: 44rem; padding: 0 1rem; color: #222; }
  h1 { font-size: 1.3rem; }
  section { border: 1px solid #ccc; border-radius: 6px; padding: .8rem 1rem; margin: 1rem 0; }
  h2 { font-size: 1rem; margin: 0 0 .5rem; }
  table { border-collapse: collapse; }
  td { padding: .15rem 1.5rem .15rem 0; }
  td:first-child { color: #666; }
  .hot, #error { color: #a00; }
  label { margin-right: 1rem; }
</style>
</head>
<body>
<h1>AS02MC04 <span id="device"></span></h1>
<p id="error"></p>
<section><h2>Card</h2><table>
  <tr><td>Identity</td><td id="identity">–</td></tr>
  <tr><td>Version</td><td id="version">–</td></tr>
  <tr><td>Link</td><td id="link">–</td></tr>
</table></section>
<section><h2>SYSMON</h2><table>
  <tr><td>Temperature</td><td id="temperature_c">–</td></tr>
  <tr><td>VCCINT</td><td id="vccint_v">–</td></tr>
  <tr><td>VCCAUX</td><td id="vccaux_v">–</td></tr>
  <tr><td>VCCBRAM</td><td id="vccbram_v">–</td></tr>
</table></section>
<section><h2>User LEDs</h2><div id="leds"></div></section>
<section><h2>DMA test</h2>
  <select id="size"><option value="4096">4 KiB</option><option value="65536">64 KiB</option>
  <option value="524288" selected>512 KiB</option></select>
  <button id="run">Run</button> <span id="dma">–</span>
</section>
<script>
const token = new URLSearchParams(location.search).get("token") || "";
history.replaceState(null, "", location.pathname);  // keep the token out of the address bar and history
const LIMIT = __TEMP_LIMIT__;
async function call(path, body) {
  const r = await fetch(path, {method: body ? "POST" : "GET", headers: {"X-Token": token,
    "Content-Type": "application/json"}, body: body ? JSON.stringify(body) : undefined});
  const data = await r.json();
  if (!r.ok) throw new Error(data.error || r.statusText);
  return data;
}
const $ = id => document.getElementById(id);
const leds = [0, 1, 2, 3].map(i => {
  const box = document.createElement("input");
  box.type = "checkbox";
  box.onchange = () => call("/api/leds", {value: leds.reduce((v, b, n) => v | (b.checked << n), 0)})
    .catch(e => { box.checked = !box.checked; $("error").textContent = "LEDs: " + e.message; });
  const label = document.createElement("label");
  label.append(box, " LED " + i);
  $("leds").append(label);
  return box;
});
let ledsRead = false;
async function refresh() {
  try {
    const s = await call("/api/status");
    $("device").textContent = "– " + s.device;
    $("identity").textContent = s.identity_ok ? "AS02 / pcie_dma" : "unexpected design";
    $("version").textContent = s.version;
    $("link").textContent = s.link_up ? "up" : "down";
    const t = s.sysmon.temperature_c;
    $("temperature_c").textContent = t.toFixed(1) + " °C";
    $("temperature_c").className = t > LIMIT ? "hot" : "";
    for (const k of ["vccint_v", "vccaux_v", "vccbram_v"]) $(k).textContent = s.sysmon[k].toFixed(3) + " V";
    if (!ledsRead) { leds.forEach((b, n) => b.checked = (s.leds >> n) & 1); ledsRead = true; }
    $("error").textContent = t > LIMIT ? "Temperature above " + LIMIT + " °C" : "";
  } catch (e) {
    $("error").textContent = e.message;
  }
}
$("run").onclick = async () => {
  $("run").disabled = true;
  $("dma").textContent = "running…";
  try {
    const r = await call("/api/dma", {bytes: Number($("size").value)});
    $("dma").textContent = `to card ${r.to_card_mbps.toFixed(0)} MB/s, from card ${r.from_card_mbps.toFixed(0)} MB/s, `
      + `data ${r.verified ? "OK" : "MISMATCH"}`;
  } catch (e) {
    $("dma").textContent = "failed: " + e.message;
  }
  $("run").disabled = false;
};
refresh();
setInterval(refresh, 1000);
</script>
</body>
</html>
""".replace("__TEMP_LIMIT__", repr(TEMP_LIMIT_C))


class Api:
    """The card operations behind the HTTP endpoints. The card handle is not thread safe, so every
    request takes the lock."""

    def __init__(self, card: Card) -> None:
        self.card = card
        self.lock = threading.Lock()

    def close(self) -> None:
        # Handler threads are daemons that server_close() does not wait for: take the lock so a
        # DMA still running in one of them is not left with a freed card handle.
        with self.lock:
            self.card.close()

    def status(self) -> dict:
        with self.lock:
            version = self.card.read32(Card.REG_VERSION)
            link = self.card.read32(Card.REG_STATUS)
            s = self.card.sysmon()
            return {
                "device": self.card.name,
                "identity_ok": self.card.identity_ok(),
                "version": f"{version >> 16}.{version & 0xFFFF}",
                "link_up": bool(link & 1),
                "leds": self.card.read32(Card.REG_LED) & 0xF,
                "sysmon": {
                    "temperature_c": round(s.temperature_c, 1),
                    "vccint_v": round(s.vccint_v, 3),
                    "vccaux_v": round(s.vccaux_v, 3),
                    "vccbram_v": round(s.vccbram_v, 3),
                },
            }


    def set_leds(self, value: int) -> dict:
        with self.lock:
            self.card.write32(Card.REG_LED, value)
            return {"leds": self.card.read32(Card.REG_LED) & 0xF}


    def dma_test(self, length: int) -> dict:
        with self.lock:
            to_card, from_card, ok = dma_throughput(self.card, length, DMA_ROUNDS)
        return {"bytes": length, "rounds": DMA_ROUNDS, "to_card_mbps": round(to_card, 1),
                "from_card_mbps": round(from_card, 1), "verified": ok}


class BadRequest(ValueError):
    pass


def int_field(body: dict, key: str, lo: int, hi: int) -> int:
    value = body.get(key)
    # bool is an int in Python; JSON true/false must not pass as 1/0.
    if not isinstance(value, int) or isinstance(value, bool) or not lo <= value <= hi:
        raise BadRequest(f"{key} must be an integer from {lo} to {hi}")
    return value


class Server(ThreadingHTTPServer):
    api: Api


def make_server(card: Card, host: str, port: int, token: str) -> Server:
    api = Api(card)

    class Handler(BaseHTTPRequestHandler):
        timeout = 10  # seconds; a client that never finishes its request cannot hold a thread
        def do_GET(self) -> None:
            path = urlsplit(self.path).path
            if not self._authorised():
                self._json(HTTPStatus.FORBIDDEN, {"error": "missing or wrong token"})
            elif path == "/":
                self._send(HTTPStatus.OK, "text/html; charset=utf-8", PAGE.encode())
            elif path == "/api/status":
                try:
                    self._json(HTTPStatus.OK, api.status())
                except As02Error as e:
                    self._json(HTTPStatus.SERVICE_UNAVAILABLE, {"error": str(e)})
            else:
                self._json(HTTPStatus.NOT_FOUND, {"error": "not found"})

        def do_POST(self) -> None:
            path = urlsplit(self.path).path
            if not self._authorised():
                self._json(HTTPStatus.FORBIDDEN, {"error": "missing or wrong token"})
                return
            try:
                body = json.loads(self._read_body() or b"{}")
                if not isinstance(body, dict):
                    raise BadRequest("body must be a JSON object")
                if path == "/api/leds":
                    self._json(HTTPStatus.OK, api.set_leds(int_field(body, "value", 0, 15)))
                elif path == "/api/dma":
                    self._json(HTTPStatus.OK, api.dma_test(int_field(body, "bytes", 1, Card.MEMORY_BYTES)))
                else:
                    self._json(HTTPStatus.NOT_FOUND, {"error": "not found"})
            except (BadRequest, json.JSONDecodeError) as e:
                self._json(HTTPStatus.BAD_REQUEST, {"error": str(e)})
            except As02Error as e:
                self._json(HTTPStatus.SERVICE_UNAVAILABLE, {"error": str(e)})

        def _read_body(self) -> bytes:
            text = self.headers.get("Content-Length") or "0"
            if not text.isdigit() or int(text) > MAX_BODY:
                raise BadRequest(f"Content-Length must be a number up to {MAX_BODY}")
            return self.rfile.read(int(text))

        def log_message(self, format: str, *args: object) -> None:
            # The default log line includes the query string, which carries the token.
            sys.stderr.write(f"{self.address_string()} {self.command} {urlsplit(self.path).path}\n")

        def _authorised(self) -> bool:
            # Header for API calls, query string so the page itself can be opened from a link.
            given = self.headers.get("X-Token") or parse_qs(urlsplit(self.path).query).get("token", [""])[0]
            return hmac.compare_digest(given.encode(), token.encode())

        def _json(self, code: HTTPStatus, body: dict) -> None:
            self._send(code, "application/json", json.dumps(body).encode())

        def _send(self, code: HTTPStatus, kind: str, data: bytes) -> None:
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(data)

    server = Server((host, port), Handler)
    server.api = api
    return server


def main(argv: list[str] | None = None, serve: bool = True) -> Server | int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--device", help="PCI address, e.g. 0000:01:00.0 (default: first card)")
    parser.add_argument("--mock", action="store_true", help="use the in-memory model of the card")
    parser.add_argument("--host", default="127.0.0.1",
                        help="address to listen on (default 127.0.0.1); the page controls hardware, so "
                             "prefer localhost or a VPN address over 0.0.0.0")
    parser.add_argument("--port", type=int, default=8402, help="TCP port (default 8402)")
    parser.add_argument("--token", default=None, help="access token (default: a new random one)")
    args = parser.parse_args(argv)
    try:
        card = Card.open(args.device, mock=args.mock)
    except As02Error as e:
        print(f"as02web: {e}. Is the card bound to vfio-pci? See sw/as02dma/README.md", file=sys.stderr)
        return 1
    token = args.token or secrets.token_urlsafe(16)
    server = make_server(card, args.host, args.port, token)
    print(f"as02web: {card.name} at http://{args.host}:{server.server_address[1]}/?token={token}", flush=True)
    if not serve:
        return server
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        server.api.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
