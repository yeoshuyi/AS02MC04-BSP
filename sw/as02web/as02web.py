#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Web interface for the AS02MC04 pcie_dma example, for machines without a display.

    sw/as02web/as02web.py --mock                          # in-memory model of the card, http://127.0.0.1:8402
    sudo sw/as02web/as02web.py --host 100.64.0.1          # first card bound to vfio-pci, on a VPN address

Same functions as the desktop GUI (sw/as02gui): identity and link, live temperature and supplies, the four
user LEDs, a DMA throughput test and the Ethernet ports. It also shows the PCI details, BAR addresses, a memory map, the design
registers and the DMA engine registers. Only the Python standard library and libas02dma are needed.
"""
from __future__ import annotations

import argparse
import hmac
import json
import os
import secrets
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "as02dma" / "python"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from as02dma import As02Error, Card, dma_throughput
from eth_test import (
    FRAME_LEN_MAX,
    FRAME_LEN_MIN,
    LOOPBACK_MODES,
    NET_SYSFS,
    BadRequest,
    EthPorts,
    Nic,
    NoEthernet,
    physical_nics,
)

DMA_ROUNDS = 16
MAX_BODY = 4096
TEMP_LIMIT_C = 85.0
SYSFS = Path("/sys/bus/pci/devices")
CLOCK_SAMPLE_S = 0.05
FPGA_PART = "xcku3p-ffvb676-1-e"

# DMA engine (XDMA, AMD PG195) register blocks: offset in BAR 1, name.
ENGINE_BLOCKS = [(0x0000, "H2C channel 0"), (0x1000, "C2H channel 0"), (0x2000, "IRQ"), (0x3000, "Config"),
                 (0x4000, "H2C SGDMA"), (0x5000, "C2H SGDMA"), (0x6000, "SGDMA common")]
ENGINE_ID_MASK, ENGINE_ID = 0xFFF00000, 0x1FC00000

# Address spaces of the card: (name, bar, offset, size, contents). bar None = only reachable by DMA.
MEMORY_MAP = [
    ("Registers", 0, 0x0000, 0x20, "ID, version, example, scratch, LEDs, status, cycle counter"),
    ("SYSMON (DRP)", 0, 0x1000, 0x400, "SYSMONE4 DRP register n at 0x1000 + 4n"),
    ("Ethernet ports", 0, 0x2000, 0x100, "SFP test ports: control, status, frame counters (version 1.1 and later)"),
    *[(name, 1, offset, 0x1000, "DMA engine registers") for offset, name in ENGINE_BLOCKS],
    ("UltraRAM", None, 0x0, Card.MEMORY_BYTES, "DMA target, AXI4 address 0"),
]

# SYSMONE4 DRP addresses (UG580): current, maximum and minimum of temperature, VCCINT, VCCAUX, VCCBRAM.
SYSMON_REGS = {"current": (0x00, 0x01, 0x02, 0x06), "max": (0x20, 0x21, 0x22, 0x23), "min": (0x24, 0x25, 0x26, 0x27)}
SYSMON_KEYS = ("temperature_c", "vccint_v", "vccaux_v", "vccbram_v")

PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>AS02MC04</title>
<style>
  body { font: 15px system-ui, sans-serif; margin: 2rem auto; max-width: 60rem; padding: 0 1rem; color: #222; }
  h1 { font-size: 1.3rem; }
  section { border: 1px solid #ccc; border-radius: 6px; padding: .8rem 1rem; margin: 1rem 0; }
  h2 { font-size: 1rem; margin: 0 0 .5rem; }
  table { border-collapse: collapse; }
  td { padding: .15rem 1.5rem .15rem 0; }
  td, th { text-align: left; }
  th { color: #666; font-weight: normal; padding: .15rem 1.5rem .15rem 0; }
  td:first-child { color: #666; }
  .mono, .num { font-family: ui-monospace, monospace; }
  .muted { color: #888; }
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
  <tr><td>FPGA</td><td id="fpga">–</td></tr>
  <tr><td>User clock</td><td id="clock">–</td></tr>
</table></section>
<section><h2>SYSMON</h2><table>
  <tr><th></th><th>Now</th><th>Min</th><th>Max</th></tr>
  <tr><td>Temperature</td><td id="temperature_c">–</td><td id="min_temperature_c">–</td><td id="max_temperature_c">–</td></tr>
  <tr><td>VCCINT</td><td id="vccint_v">–</td><td id="min_vccint_v">–</td><td id="max_vccint_v">–</td></tr>
  <tr><td>VCCAUX</td><td id="vccaux_v">–</td><td id="min_vccaux_v">–</td><td id="max_vccaux_v">–</td></tr>
  <tr><td>VCCBRAM</td><td id="vccbram_v">–</td><td id="min_vccbram_v">–</td><td id="max_vccbram_v">–</td></tr>
</table><p class="muted">Min and max since the FPGA was configured.</p></section>
<section><h2>PCI</h2><table id="pci"></table></section>
<section><h2>Memory map</h2><table id="map"></table>
  <p class="muted">Bus addresses as the kernel assigned them; inside a virtual machine these are guest addresses.</p>
</section>
<section><h2>Design registers (BAR 0)</h2><table id="regs"></table></section>
<section><h2>DMA engine (BAR 1)</h2><table id="engine"></table><table id="channels"></table></section>
<section><h2>User LEDs</h2><div id="leds"></div></section>
<section><h2>DMA test</h2>
  <select id="size"><option value="4096">4 KiB</option><option value="65536">64 KiB</option>
  <option value="524288" selected>512 KiB</option></select>
  <button id="run">Run</button> <span id="dma">–</span>
</section>
<section><h2>Ethernet</h2>
  <p id="eth_absent" class="muted" hidden>This design has no Ethernet ports (load pcie_dma 1.1 or later).</p>
  <div id="eth" hidden>
    <table id="eth_ports"></table>
    <p>Port <select id="cfg_port"><option value="0">0</option><option value="1">1</option></select>
    loopback <select id="cfg_loopback"><option value="off">off</option><option value="near-end">near-end</option>
    <option value="far-end">far-end</option></select>
    <label><input type="checkbox" id="cfg_tx"> invert TX</label><label><input type="checkbox" id="cfg_rx"> invert RX</label>
    <button id="cfg_apply">Apply</button> <span id="cfg_result" class="muted"></span></p>
    <p><b>Loopback self-test</b>: port <select id="lb_port"><option value="0">0</option><option value="1">1</option></select>
    <select id="lb_seconds"><option value="1">1 s</option><option value="3" selected>3 s</option><option value="10">10 s</option></select>
    frame <input id="lb_len" type="number" min="60" max="9000" value="1514" size="5">
    <button id="lb_run">Run</button><br><span id="lb_result">–</span></p>
    <p><b>Test against host NIC</b>: port <select id="nic_port"><option value="0">0</option><option value="1">1</option></select>
    <select id="nic_name"></select>
    <select id="nic_seconds"><option value="1">1 s</option><option value="3" selected>3 s</option><option value="10">10 s</option></select>
    frame <input id="nic_len" type="number" min="60" max="9000" value="1514" size="5">
    frames <input id="nic_count" type="number" min="1" max="100000" value="10000" size="7">
    <button id="nic_run">Run</button><br><span id="nic_result">–</span></p>
    <p class="muted">The tests change the port's loopback mode and the NIC's link and IPv6 settings while they run, then restore them.</p>
  </div>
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
const hex = (v, w = 8) => "0x" + v.toString(16).toUpperCase().padStart(w, "0");
const size = b => b >= 1024 ? (b / 1024) + " KiB" : b + " B";
function table(id, head, rows) {
  const t = $(id);
  t.replaceChildren();
  const add = (cells, tag) => {
    const tr = t.insertRow();
    for (const c of cells) {
      const td = document.createElement(tag);
      td.textContent = c === null || c === undefined ? "–" : c;
      if (tag === "td" && /^0x|^[0-9]+$/.test(String(c))) td.className = "mono";
      tr.append(td);
    }
  };
  if (head) add(head, "th");
  rows.forEach(r => add(r, "td"));
}
async function telemetry() {
  try {
    const t = await call("/api/telemetry");
    $("fpga").textContent = t.fpga;
    $("clock").textContent = t.clock_mhz.toFixed(1) + " MHz (cycle counter)";
    for (const kind of ["min", "max"])
      for (const [k, v] of Object.entries(t.sysmon[kind]))
        $(kind + "_" + k).textContent = k === "temperature_c" ? v.toFixed(1) + " °C" : v.toFixed(3) + " V";
    const p = t.pci;
    table("pci", null, p ? [
      ["Address", p.address], ["Vendor:device", p.vendor + ":" + p.device], ["Subsystem", p.subsystem],
      ["Class", p.class], ["Link", p.link.speed === null ? null
        : `${p.link.speed} x${p.link.width} (card max ${p.link.max_speed} x${p.link.max_width})`],
      ["IOMMU group", p.iommu_group], ["Driver", p.driver],
      ...t.bars.map(b => ["BAR " + b.index, `${hex(b.address)}, ${size(b.size)}`]),
    ] : [["Address", "mock card, no PCI device"]]);
    table("map", ["Space", "Offset", "Bus address", "Size", "Block", "Contents"], t.memory_map.map(m =>
      [m.space, hex(m.offset, 4), m.address === null ? null : hex(m.address), size(m.size), m.name, m.contents]));
    table("regs", ["Offset", "Name", "Value", "Decoded"], t.registers.map(r =>
      [hex(r.offset, 4), r.name, hex(r.value), r.decoded]));
    const e = t.engine;
    table("engine", ["Offset", "Block", "Identifier", "Version"], e.blocks.map(b =>
      [hex(b.offset, 4), b.name, hex(b.identifier) + (b.valid ? "" : " (unexpected)"), b.version]));
    table("channels", ["Channel", "Control", "Status", "Descriptors completed"], [
      ...e.channels.map(c => [c.name, hex(c.control), hex(c.status) + (c.busy ? " busy" : " idle"), c.completed]),
      ["Max payload", size(e.config.max_payload_bytes)], ["Max read request", size(e.config.max_read_request_bytes)],
      ["Data path", e.config.data_width_bits + " bits"], ["System ID", hex(e.config.system_id, 4)]]);
  } catch (e) {
    $("error").textContent = "telemetry: " + e.message;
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
const yesNo = v => v ? "yes" : "no";
let ethBusy = false;
function setEthButtons() {
  for (const id of ["cfg_apply", "lb_run", "nic_run"]) $(id).disabled = ethBusy;
}
async function ethernet() {
  if (ethBusy) return;
  try {
    const e = await call("/api/ethernet");
    $("eth_absent").hidden = e.present;
    $("eth").hidden = !e.present;
    if (!e.present) return;
    const row = (label, f) => [label, ...e.ports.map(f)];
    table("eth_ports", ["", ...e.ports.map(p => "SFP" + p.port)], [
      row("Module", p => p.module_present ? "present" : "absent"),
      row("Loss of signal", p => yesNo(p.los)), row("TX fault", p => yesNo(p.tx_fault)),
      row("Block lock", p => yesNo(p.block_lock)), row("Loopback", p => p.loopback),
      row("Polarity inverted", p => `TX ${yesNo(p.tx_polarity_inverted)}, RX ${yesNo(p.rx_polarity_inverted)}`),
      row("TX frames", p => p.tx_frames), row("RX good", p => p.rx_ok), row("RX bad", p => p.rx_bad),
      row("RX sequence errors", p => p.rx_seq_err),
      ["Transceiver", `QPLL lock ${yesNo(e.qpll_lock)}, frame length ${e.frame_len}`]]);
    const names = e.nics.join(",");
    if (names !== $("nic_name").dataset.names) {
      $("nic_name").dataset.names = names;
      $("nic_name").replaceChildren(...e.nics.map(n => new Option(n, n)));
    }
  } catch (err) {
    $("error").textContent = "ethernet: " + err.message;
  }
}
async function ethRun(result, path, body, describe) {
  ethBusy = true;
  setEthButtons();
  $(result).textContent = "running…";
  try {
    $(result).textContent = describe(await call(path, body));
  } catch (err) {
    $(result).textContent = "failed: " + err.message;
  }
  ethBusy = false;
  setEthButtons();
  ethernet();
}
const verdict = r => (r.pass ? "pass" : "FAIL") + (r.message ? ": " + r.message : "");
$("cfg_apply").onclick = () => ethRun("cfg_result", "/api/ethernet/config", {
  port: Number($("cfg_port").value), loopback: $("cfg_loopback").value,
  tx_polarity_inverted: $("cfg_tx").checked, rx_polarity_inverted: $("cfg_rx").checked}, () => "applied");
$("lb_run").onclick = () => ethRun("lb_result", "/api/ethernet/loopback_test", {
  port: Number($("lb_port").value), seconds: Number($("lb_seconds").value), frame_len: Number($("lb_len").value)},
  r => verdict(r) + (r.message ? "" : `: sent ${r.tx_frames}, received ${r.rx_ok}, bad ${r.rx_bad}, `
    + `sequence errors ${r.rx_seq_err}, ${r.gbps} Gbit/s on the wire`));
$("nic_run").onclick = () => ethRun("nic_result", "/api/ethernet/peer_test", {
  port: Number($("nic_port").value), interface: $("nic_name").value, seconds: Number($("nic_seconds").value),
  frame_len: Number($("nic_len").value), count: Number($("nic_count").value)},
  r => {
    if (r.message) return verdict(r);
    const a = r.fpga_to_nic, b = r.nic_to_fpga;
    return verdict(r) + `. FPGA to NIC ${a.pass ? "pass" : "FAIL"}: sent ${a.tx_frames}, NIC received `
      + `${a.nic_rx_packets}, missed ${a.nic_rx_missed_errors}, CRC errors ${a.nic_rx_crc_errors}, errors `
      + `${a.nic_rx_errors}, dropped ${a.nic_rx_dropped}. NIC to FPGA ${b.pass ? "pass" : "FAIL"}: sent ${b.sent}, `
      + `received ${b.rx_ok}, bad ${b.rx_bad}, sequence errors ${b.rx_seq_err}.`;
  });
refresh();
setInterval(refresh, 1000);
telemetry();
setInterval(telemetry, 5000);
ethernet();
setInterval(ethernet, 2000);
</script>
</body>
</html>
""".replace("__TEMP_LIMIT__", repr(TEMP_LIMIT_C))


class Api:
    """The card operations behind the HTTP endpoints. The card handle is not thread safe, so every
    request takes the lock."""

    def __init__(self, card: Card, sysfs: Path = SYSFS, pci_address: str | None = None,
                 net_sysfs: Path = NET_SYSFS) -> None:
        self.card = card
        self.lock = threading.Lock()
        self.sysfs = sysfs
        self.pci_address = pci_address
        self.net_sysfs = net_sysfs
        self.eth = EthPorts(card, lambda name: Nic.open(name, net_sysfs, exclude_pci=pci_address))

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


    def telemetry(self) -> dict:
        with self.lock:
            regs = [(name, getattr(Card, "REG_" + name)) for name in
                    ("ID", "VERSION", "EXAMPLE", "SCRATCH", "LED", "STATUS", "CYCLES")]
            values = {name: self.card.read32(addr) for name, addr in regs}
            clock_mhz = self._clock_mhz()
            sysmon = {kind: dict(zip(SYSMON_KEYS, (self._sysmon(r, i) for i, r in enumerate(addrs))))
                      for kind, addrs in SYSMON_REGS.items()}
            engine = self._engine()
        bars = read_bars(self.sysfs, self.pci_address) if self.pci_address else []
        base = {b["index"]: b["address"] for b in bars}
        return {
            "fpga": FPGA_PART,
            "registers": [{"name": name, "offset": addr, "value": values[name], "decoded": decode(name, values[name])}
                          for name, addr in regs],
            "clock_mhz": clock_mhz,
            "sysmon": sysmon,
            "engine": engine,
            "pci": read_pci(self.sysfs, self.pci_address) if self.pci_address else None,
            "bars": bars,
            "memory_map": [{"name": name, "space": "DMA" if bar is None else f"BAR{bar}", "bar": bar,
                            "offset": offset, "size": size,
                            "address": base[bar] + offset if bar in base else None, "contents": what}
                           for name, bar, offset, size, what in MEMORY_MAP],
        }

    def _clock_mhz(self) -> float:
        # The cycle counter runs on the PCIe user clock; two samples a known time apart give its frequency.
        t0, c0 = time.perf_counter(), self.card.read32(Card.REG_CYCLES)
        time.sleep(CLOCK_SAMPLE_S)
        t1, c1 = time.perf_counter(), self.card.read32(Card.REG_CYCLES)
        return ((c1 - c0) & 0xFFFFFFFF) / (t1 - t0) / 1e6

    def _sysmon(self, reg: int, index: int) -> float:
        # Transfer functions from UG580: temperature, then three supplies on the 3 V scale.
        code = self.card.read32(Card.SYSMON_BASE + 4 * reg) & 0xFFFF
        if index == 0:
            return round(code * 509.3140064 / 65536 - 280.23087870, 1)
        return round(code * 3.0 / 65536, 3)

    def _engine(self) -> dict:
        blocks = []
        for offset, name in ENGINE_BLOCKS:
            ident = self.card.read_engine32(offset)
            blocks.append({"offset": offset, "name": name, "identifier": ident,
                           "valid": ident & ENGINE_ID_MASK == ENGINE_ID, "version": ident & 0xFF})
        channels = []
        for offset, name in ENGINE_BLOCKS[:2]:
            status = self.card.read_engine32(offset + 0x40)
            channels.append({"name": name, "control": self.card.read_engine32(offset + 0x04), "status": status,
                             "busy": bool(status & 1), "completed": self.card.read_engine32(offset + 0x48)})
        cfg = 0x3000
        return {"blocks": blocks, "channels": channels, "config": {
            "max_payload_bytes": 128 << (self.card.read_engine32(cfg + 0x08) & 7),
            "max_read_request_bytes": 128 << (self.card.read_engine32(cfg + 0x0C) & 7),
            "system_id": self.card.read_engine32(cfg + 0x10) & 0xFFFF,
            "data_width_bits": 64 << (self.card.read_engine32(cfg + 0x18) & 7),
        }}

    def set_leds(self, value: int) -> dict:
        with self.lock:
            self.card.write32(Card.REG_LED, value)
            return {"leds": self.card.read32(Card.REG_LED) & 0xF}


    def dma_test(self, length: int) -> dict:
        with self.lock:
            to_card, from_card, ok = dma_throughput(self.card, length, DMA_ROUNDS)
        return {"bytes": length, "rounds": DMA_ROUNDS, "to_card_mbps": round(to_card, 1),
                "from_card_mbps": round(from_card, 1), "verified": ok}

    # The Ethernet tests run for seconds with the card lock held, so other requests wait for them.
    def ethernet_status(self) -> dict:
        with self.lock:
            status = self.eth.status()
        return {**status, "nics": physical_nics(self.net_sysfs, self.pci_address) if status["present"] else []}

    def ethernet_config(self, port: int, loopback: str, tx_inv: bool, rx_inv: bool) -> dict:
        with self.lock:
            return self.eth.configure(port, loopback, tx_inv, rx_inv)

    def ethernet_loopback_test(self, port: int, seconds: int, frame_len: int) -> dict:
        with self.lock:
            return self.eth.loopback_test(port, seconds, frame_len)

    def ethernet_peer_test(self, port: int, interface: str, seconds: int, frame_len: int, count: int) -> dict:
        with self.lock:
            return self.eth.peer_test(port, interface, seconds, frame_len, count)


def decode(name: str, value: int) -> str:
    if name in ("ID", "EXAMPLE"):
        return value.to_bytes(4, "big").decode("ascii", "replace")
    if name == "VERSION":
        return f"{value >> 16}.{value & 0xFFFF}"
    if name == "STATUS":
        return f"link {'up' if value & 1 else 'down'}, MSI {'on' if value & 2 else 'off'}"
    if name == "LED":
        return format(value & 0xF, "04b")
    return str(value) if name == "CYCLES" else f"{value:#010x}"


def _sysfs_text(path: Path) -> str | None:
    try:
        return path.read_text().strip()
    except OSError:
        return None


def read_pci(sysfs: Path, address: str) -> dict:
    """Identity, link and binding of the card from sysfs. Values are None where the kernel has no file."""
    d = sysfs / address
    text = {name: _sysfs_text(d / name) for name in
            ("vendor", "device", "subsystem_vendor", "subsystem_device", "class", "current_link_speed",
             "current_link_width", "max_link_speed", "max_link_width")}
    hexid = {k: v.removeprefix("0x") if v else None for k, v in text.items()}
    width = {k: int(v) if v and v.isdigit() else None for k, v in text.items() if k.endswith("width")}
    link = lambda name: os.path.basename(os.readlink(d / name)) if (d / name).is_symlink() else None
    return {
        "address": address,
        "vendor": hexid["vendor"], "device": hexid["device"],
        "subsystem": f"{hexid['subsystem_vendor']}:{hexid['subsystem_device']}" if hexid["subsystem_vendor"] else None,
        "class": hexid["class"],
        "link": {"speed": text["current_link_speed"], "width": width["current_link_width"],
                 "max_speed": text["max_link_speed"], "max_width": width["max_link_width"]},
        "iommu_group": link("iommu_group"), "driver": link("driver"),
    }


def read_bars(sysfs: Path, address: str) -> list[dict]:
    """The card's memory BARs as the kernel assigned them: bus address and size. In a guest these are
    guest physical addresses."""
    bars = []
    for index, line in enumerate((_sysfs_text(sysfs / address / "resource") or "").splitlines()[:6]):
        start, end, _flags = (int(x, 16) for x in line.split())
        if end > start:
            bars.append({"index": index, "address": start, "size": end - start + 1})
    return bars


def int_field(body: dict, key: str, lo: int, hi: int) -> int:
    value = body.get(key)
    # bool is an int in Python; JSON true/false must not pass as 1/0.
    if not isinstance(value, int) or isinstance(value, bool) or not lo <= value <= hi:
        raise BadRequest(f"{key} must be an integer from {lo} to {hi}")
    return value


def bool_field(body: dict, key: str) -> bool:
    value = body.get(key)
    if not isinstance(value, bool):
        raise BadRequest(f"{key} must be true or false")
    return value


def choice_field(body: dict, key: str, choices: tuple[str, ...]) -> str:
    value = body.get(key)
    if value not in choices:
        raise BadRequest(f"{key} must be one of {', '.join(choices)}")
    return value


def string_field(body: dict, key: str) -> str:
    value = body.get(key)
    if not isinstance(value, str) or not value:
        raise BadRequest(f"{key} must be a string")
    return value


class Server(ThreadingHTTPServer):
    api: Api


def make_server(card: Card, host: str, port: int, token: str, sysfs: Path = SYSFS,
                pci_address: str | None = None, net_sysfs: Path = NET_SYSFS) -> Server:
    api = Api(card, sysfs, pci_address, net_sysfs)

    class Handler(BaseHTTPRequestHandler):
        timeout = 10  # seconds; a client that never finishes its request cannot hold a thread
        def do_GET(self) -> None:
            path = urlsplit(self.path).path
            if not self._authorised():
                self._json(HTTPStatus.FORBIDDEN, {"error": "missing or wrong token"})
            elif path == "/":
                self._send(HTTPStatus.OK, "text/html; charset=utf-8", PAGE.encode())
            elif path in ("/api/status", "/api/telemetry", "/api/ethernet"):
                reads = {"/api/status": api.status, "/api/telemetry": api.telemetry, "/api/ethernet": api.ethernet_status}
                try:
                    self._json(HTTPStatus.OK, reads[path]())
                except (As02Error, OSError, ValueError) as e:
                    # OSError and ValueError come from sysfs: a device removed mid-read, or a malformed file.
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
                elif path == "/api/ethernet/config":
                    self._json(HTTPStatus.OK, api.ethernet_config(
                        int_field(body, "port", 0, 1), choice_field(body, "loopback", tuple(LOOPBACK_MODES)),
                        bool_field(body, "tx_polarity_inverted"), bool_field(body, "rx_polarity_inverted")))
                elif path == "/api/ethernet/loopback_test":
                    self._json(HTTPStatus.OK, api.ethernet_loopback_test(
                        int_field(body, "port", 0, 1), int_field(body, "seconds", 1, 10),
                        int_field(body, "frame_len", FRAME_LEN_MIN, FRAME_LEN_MAX)))
                elif path == "/api/ethernet/peer_test":
                    self._json(HTTPStatus.OK, api.ethernet_peer_test(
                        int_field(body, "port", 0, 1), string_field(body, "interface"),
                        int_field(body, "seconds", 1, 10), int_field(body, "frame_len", FRAME_LEN_MIN, FRAME_LEN_MAX),
                        int_field(body, "count", 1, 100000)))
                else:
                    self._json(HTTPStatus.NOT_FOUND, {"error": "not found"})
            except (BadRequest, json.JSONDecodeError) as e:
                self._json(HTTPStatus.BAD_REQUEST, {"error": str(e)})
            except NoEthernet as e:
                self._json(HTTPStatus.CONFLICT, {"error": str(e)})
            except (As02Error, OSError) as e:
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
    # The library names a VFIO card by its PCI address, e.g. "0000:01:00.0 (no-IOMMU)"; the mock has none.
    server = make_server(card, args.host, args.port, token, pci_address=None if args.mock else card.name.split()[0])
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
