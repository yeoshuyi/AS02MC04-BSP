# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
"""Tests of the Ethernet port tests of the web interface against the mock card."""
from __future__ import annotations

import gc
import json
import subprocess
import sys
import threading
import urllib.error
import urllib.request
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "as02web"))

import as02web
import eth_test
from as02dma import Card

TOKEN = "test-token"
CTRL, FRAME_LEN, TX_FRAMES0 = Card.ETH_BASE + 0x10, Card.ETH_BASE + 0x14, Card.ETH_BASE + 0x20
INTERFACES_IN_USE = eth_test.interfaces_in_use


@pytest.fixture(autouse=True)
def no_host_interfaces_in_use(monkeypatch: pytest.MonkeyPatch) -> None:
    """Keep the tests independent of the machine's own interfaces and of the `ip` tool."""
    monkeypatch.setattr(eth_test, "interfaces_in_use", lambda: set())


class FakeNic:
    """A host NIC cabled to port 0. It counts as received every frame the FPGA sent, like a healthy link."""

    def __init__(self, card: Card, up: bool = False, ipv6_off: bool = False, carrier: bool = True,
                 mtu: int = 1500) -> None:
        self.card, self.up, self.ipv6_off, self._carrier, self._mtu = card, up, ipv6_off, carrier, mtu
        self.events: list[tuple[str, bool]] = []
        self.sent: list[tuple[int, int]] = []
        self.first_tx: int | None = None

    def carrier(self) -> bool:
        return self._carrier

    def is_up(self) -> bool:
        return self.up

    def set_up(self, up: bool) -> None:
        self.up = up
        self.events.append(("up", up))

    def ipv6_disabled(self) -> bool:
        return self.ipv6_off

    def set_ipv6_disabled(self, disabled: bool) -> None:
        self.ipv6_off = disabled
        self.events.append(("ipv6_off", disabled))

    def mtu(self) -> int:
        return self._mtu

    def set_mtu(self, mtu: int) -> None:
        self._mtu = mtu
        self.events.append(("mtu", mtu))

    def stats(self) -> dict[str, int]:
        tx = self.card.read32(TX_FRAMES0)   # the generator is off whenever the test reads the NIC
        if self.first_tx is None:
            self.first_tx = tx
        return {**dict.fromkeys(eth_test.Nic.STAT_FILES, 0), "rx_packets": tx - self.first_tx}

    def send_frames(self, count: int, length: int) -> None:
        self.sent.append((count, length))


@dataclass
class Setup:
    base: str
    card: Card
    server: as02web.Server
    net: Path

    def request(self, path: str, body: dict | None = None) -> tuple[int, Any]:
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, headers={"X-Token": TOKEN,
                                                                          "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read())


def make_net(root: Path) -> Path:
    net = root / "net"
    for name, physical in (("lo", False), ("ens16f0", True), ("ens16f1", True)):
        (net / name).mkdir(parents=True)
        if physical:
            (net / name / "device").symlink_to("../../../0000:03:00.0")
    return net


@pytest.fixture
def setup(tmp_path: Path) -> Iterator[Setup]:
    gc.collect()   # see test_as02web: Tk garbage must not be collected on a server thread
    card = Card.open(mock=True)
    net = make_net(tmp_path)
    server = as02web.make_server(card, "127.0.0.1", 0, TOKEN, net_sysfs=net)
    server.api.eth.lock_wait_s = server.api.eth.peer_wait_s = 0.2
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield Setup(f"http://127.0.0.1:{server.server_address[1]}", card, server, net)
    server.shutdown()
    server.server_close()
    card.close()


def test_status_shows_the_mock_ports(setup: Setup) -> None:
    code, s = setup.request("/api/ethernet")
    assert code == 200
    assert s["present"] is True
    assert (s["qpll_lock"], s["tx_reset_done"], s["rx_reset_done"], s["frame_len"]) == (True, True, True, 1514)
    p0, p1 = s["ports"]
    assert (p0["module_present"], p0["los"], p0["power_good"], p0["block_lock"]) == (True, False, True, False)
    assert (p1["module_present"], p1["los"], p1["power_good"], p1["block_lock"]) == (False, True, True, False)
    assert p0["loopback"] == "off" and p0["generator"] is False
    assert s["nics"] == ["ens16f0", "ens16f1"]
    assert setup.request("/api/status")[1]["version"] == "1.1"


def test_config_near_end_loopback_gives_block_lock(setup: Setup) -> None:
    body = {"port": 0, "loopback": "near-end", "tx_polarity_inverted": False, "rx_polarity_inverted": True}
    code, s = setup.request("/api/ethernet/config", body)
    assert code == 200
    assert [p["block_lock"] for p in s["ports"]] == [True, False]
    assert s["ports"][0]["loopback"] == "near-end"
    assert (s["ports"][0]["tx_polarity_inverted"], s["ports"][0]["rx_polarity_inverted"]) == (False, True)
    assert setup.card.read32(CTRL) == 0x4020


@pytest.mark.parametrize("change", [{"port": 2}, {"port": -1}, {"loopback": "sideways"}, {"loopback": 2},
                                    {"tx_polarity_inverted": 1}, {"rx_polarity_inverted": "yes"}])
def test_config_refuses_bad_values(setup: Setup, change: dict) -> None:
    body = {"port": 0, "loopback": "off", "tx_polarity_inverted": False, "rx_polarity_inverted": False, **change}
    assert setup.request("/api/ethernet/config", body)[0] == 400
    assert setup.card.read32(CTRL) == 0


def test_config_refused_while_a_generator_runs(setup: Setup) -> None:
    setup.card.write32(CTRL, 1)
    body = {"port": 0, "loopback": "near-end", "tx_polarity_inverted": False, "rx_polarity_inverted": False}
    code, r = setup.request("/api/ethernet/config", body)
    assert code == 400 and "generator" in r["error"]


def test_loopback_test_passes_and_restores_registers(setup: Setup) -> None:
    setup.card.write32(CTRL, 0x2000)
    setup.card.write32(FRAME_LEN, 2000)
    code, r = setup.request("/api/ethernet/loopback_test", {"port": 0, "seconds": 1, "frame_len": 100})
    assert code == 200
    assert r["pass"] is True
    assert r["tx_frames"] > 0 and r["rx_ok"] == r["tx_frames"]
    assert (r["rx_bad"], r["rx_seq_err"], r["frame_len"], r["seconds"]) == (0, 0, 100, 1)
    assert r["gbps"] > 0
    assert setup.card.read32(CTRL) == 0x2000
    assert setup.card.read32(FRAME_LEN) == 2000


def test_loopback_test_counts_frames_on_port_1(setup: Setup) -> None:
    # Port 1's counters sit 0x10 above port 0's (0x30..0x3C in the Ethernet block).
    code, r = setup.request("/api/ethernet/loopback_test", {"port": 1, "seconds": 1, "frame_len": 100})
    assert code == 200
    assert r["pass"] is True and r["tx_frames"] > 0 and r["rx_ok"] == r["tx_frames"]


def test_loopback_test_fails_with_mismatched_polarity(setup: Setup) -> None:
    body = {"port": 0, "loopback": "near-end", "tx_polarity_inverted": True, "rx_polarity_inverted": False}
    assert setup.request("/api/ethernet/config", body)[0] == 200
    code, r = setup.request("/api/ethernet/loopback_test", {"port": 0, "seconds": 1, "frame_len": 1514})
    assert code == 200
    assert r["pass"] is False and r["tx_frames"] > 0 and r["rx_ok"] == 0
    assert setup.card.read32(CTRL) == 0x1020


def test_loopback_test_on_a_port_without_module_reports_no_lock(setup: Setup, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(eth_test.EthPorts, "_block_lock", lambda self, port: False)
    code, r = setup.request("/api/ethernet/loopback_test", {"port": 1, "seconds": 1, "frame_len": 1514})
    assert code == 200
    assert r["pass"] is False and "no block lock" in r["message"]
    assert setup.card.read32(CTRL) == 0


@pytest.mark.parametrize("change", [{"port": 2}, {"seconds": 0}, {"seconds": 11}, {"frame_len": 59},
                                    {"frame_len": 9001}])
def test_loopback_test_validates_input(setup: Setup, change: dict) -> None:
    assert setup.request("/api/ethernet/loopback_test", {"port": 0, "seconds": 1, "frame_len": 1514, **change})[0] == 400


def force_block_lock(monkeypatch: pytest.MonkeyPatch) -> None:
    # The mock has no peer, so it never locks with loopback off. The status read stays: it advances the counters.
    monkeypatch.setattr(eth_test.EthPorts, "_block_lock", lambda self, port: bool(self._read(0x18) or True))


def use_fake_nic(setup: Setup, nic: FakeNic, monkeypatch: pytest.MonkeyPatch) -> None:
    force_block_lock(monkeypatch)
    setup.server.api.eth.open_nic = lambda name: nic


def test_peer_test_restores_the_nic_and_reports_both_directions(setup: Setup, monkeypatch: pytest.MonkeyPatch) -> None:
    # The mock cannot receive host frames, so only the FPGA to NIC direction can pass.
    force_block_lock(monkeypatch)
    nic = FakeNic(setup.card, up=False, ipv6_off=False)
    setup.server.api.eth.open_nic = lambda name: nic
    body = {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 100, "count": 5}
    code, r = setup.request("/api/ethernet/peer_test", body)
    assert code == 200
    assert r["pass"] is False
    assert r["fpga_to_nic"]["pass"] is True
    assert r["fpga_to_nic"]["tx_frames"] > 0 and r["fpga_to_nic"]["nic_rx_packets"] == r["fpga_to_nic"]["tx_frames"]
    assert r["nic_to_fpga"] == {"pass": False, "sent": 5, "rx_ok": 0, "rx_bad": 0, "rx_seq_err": 0}
    assert nic.sent == [(5, 100)]
    assert nic.events == [("ipv6_off", True), ("up", True), ("up", False), ("ipv6_off", False)]
    assert setup.card.read32(CTRL) == 0 and setup.card.read32(FRAME_LEN) == 1514


def test_peer_test_leaves_a_nic_that_was_up_alone(setup: Setup, monkeypatch: pytest.MonkeyPatch) -> None:
    force_block_lock(monkeypatch)
    nic = FakeNic(setup.card, up=True, ipv6_off=True)
    setup.server.api.eth.open_nic = lambda name: nic
    body = {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 60, "count": 1}
    assert setup.request("/api/ethernet/peer_test", body)[0] == 200
    assert nic.events == []


def test_peer_test_without_link_fails_with_a_message_and_restores(setup: Setup) -> None:
    nic = FakeNic(setup.card, up=False, carrier=False)
    setup.server.api.eth.open_nic = lambda name: nic
    body = {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 1514, "count": 1}
    code, r = setup.request("/api/ethernet/peer_test", body)
    assert code == 200
    assert r["pass"] is False
    assert r["message"] == "no link within 0.2 s: FPGA block lock no, ens16f0 carrier no"
    assert nic.up is False and nic.ipv6_off is False and nic.sent == []


@pytest.mark.parametrize("name", ["nosuch", "../x", "lo", "", "ens16f0/..", ".."])
def test_peer_test_rejects_unknown_interfaces(setup: Setup, name: str) -> None:
    body = {"port": 0, "interface": name, "seconds": 1, "frame_len": 1514, "count": 1}
    assert setup.request("/api/ethernet/peer_test", body)[0] == 400


def test_a_design_without_ethernet_answers_409(setup: Setup, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(eth_test, "has_ethernet", lambda version: False)
    code, s = setup.request("/api/ethernet")
    assert (code, s["present"]) == (200, False)
    bodies = {"/api/ethernet/config": {"port": 0, "loopback": "off", "tx_polarity_inverted": False,
                                       "rx_polarity_inverted": False},
              "/api/ethernet/loopback_test": {"port": 0, "seconds": 1, "frame_len": 1514},
              "/api/ethernet/peer_test": {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 1514,
                                          "count": 1}}
    for path, body in bodies.items():
        assert setup.request(path, body) == (409, {"error": "this design has no Ethernet ports"})


def test_ethernet_needs_the_token(setup: Setup) -> None:
    req = urllib.request.Request(setup.base + "/api/ethernet")
    with pytest.raises(urllib.error.HTTPError) as e:
        urllib.request.urlopen(req, timeout=10)
    assert e.value.code == 403


@pytest.mark.parametrize(("version", "present"), [(0x00010000, False), (0x00010001, True), (0x00020000, True)])
def test_ethernet_needs_design_version_1_1(version: int, present: bool) -> None:
    assert eth_test.has_ethernet(version) is present


def test_loopback_verdict() -> None:
    assert eth_test.loopback_passes(1000, 1000, 0, 0, False)
    assert not eth_test.loopback_passes(0, 0, 0, 0, False)
    assert not eth_test.loopback_passes(1000, 999, 0, 0, False)
    assert not eth_test.loopback_passes(1000, 1000, 1, 0, False)
    # Logged on the card: the first loopback run after a host sent frames resyncs the checker once, no frame lost.
    assert eth_test.loopback_passes(28410675, 28410675, 0, 1, False)
    assert not eth_test.loopback_passes(1000, 1000, 0, 2, False)
    assert not eth_test.loopback_passes(1000, 1000, 0, 0, True)


def nic_stats(**change: int) -> dict[str, int]:
    return {**dict.fromkeys(eth_test.Nic.STAT_FILES, 0), "rx_packets": 1000, **change}


def test_fpga_to_nic_verdict() -> None:
    assert eth_test.fpga_to_nic_passes(1000, nic_stats())
    assert eth_test.fpga_to_nic_passes(1000, nic_stats(rx_packets=900, rx_missed_errors=100))
    assert eth_test.fpga_to_nic_passes(1000, nic_stats(rx_dropped=50))   # dropped by the host, still received
    assert not eth_test.fpga_to_nic_passes(1000, nic_stats(rx_packets=999))
    assert not eth_test.fpga_to_nic_passes(1000, nic_stats(rx_crc_errors=1))
    assert not eth_test.fpga_to_nic_passes(1000, nic_stats(rx_errors=1))
    assert not eth_test.fpga_to_nic_passes(0, nic_stats(rx_packets=0))
    for error in ("rx_length_errors", "rx_over_errors", "rx_fifo_errors", "rx_frame_errors"):
        assert not eth_test.fpga_to_nic_passes(1000, nic_stats(**{error: 1}))


def test_frames_the_nic_lost_without_counting_are_reported() -> None:
    # Logged with an X520 in a VM and 60-byte frames: no errors, but 7.4 M frames unaccounted.
    seen = nic_stats(rx_packets=13910865, rx_missed_errors=21306536)
    assert not eth_test.fpga_to_nic_passes(42614721, seen)
    assert eth_test.nic_uncounted(42614721, seen) == 7397320
    assert eth_test.nic_uncounted(1000, nic_stats()) == 0


def test_peer_test_raises_the_mtu_for_jumbo_frames_and_restores_it(setup: Setup,
                                                                   monkeypatch: pytest.MonkeyPatch) -> None:
    nic = FakeNic(setup.card)
    use_fake_nic(setup, nic, monkeypatch)
    setup.request("/api/ethernet/peer_test", {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 9000,
                                              "count": 10})
    assert ("mtu", 8986) in nic.events and nic.mtu() == 1500   # 9000 - 14 bytes of header, then restored
    assert nic.sent == [(10, 9000)]


def test_peer_test_keeps_the_mtu_when_frames_fit(setup: Setup, monkeypatch: pytest.MonkeyPatch) -> None:
    nic = FakeNic(setup.card)
    use_fake_nic(setup, nic, monkeypatch)
    setup.request("/api/ethernet/peer_test", {"port": 0, "interface": "ens16f0", "seconds": 1, "frame_len": 1514,
                                              "count": 10})
    assert not [e for e in nic.events if e[0] == "mtu"]


def test_nic_to_fpga_verdict() -> None:
    assert eth_test.nic_to_fpga_passes(100, 100, 0, 0)
    assert eth_test.nic_to_fpga_passes(100, 100, 0, 1)   # one resync to the first frame
    assert not eth_test.nic_to_fpga_passes(100, 100, 0, 2)
    assert not eth_test.nic_to_fpga_passes(100, 99, 0, 0)
    assert not eth_test.nic_to_fpga_passes(100, 100, 1, 0)


def test_counter_delta_wraps_at_32_bits() -> None:
    assert eth_test.counter_delta({"a": 5, "b": 10}, {"a": 0xFFFFFFFE, "b": 4}) == {"a": 7, "b": 6}


def test_line_rate_counts_preamble_gap_and_fcs() -> None:
    # 1,000,000 frames of 1514 bytes: (1514 + 4 + 8 + 12) * 8 bits each over one second.
    assert eth_test.line_rate_gbps(1_000_000, 1514, 1.0) == pytest.approx(12.304)


def test_nic_reads_sysfs(tmp_path: Path) -> None:
    net, conf = make_net(tmp_path), tmp_path / "ipv6"
    (conf / "ens16f0").mkdir(parents=True)
    files = {"address": "02:00:00:aa:bb:cc\n", "carrier": "1\n", "flags": "0x1003\n",
             "statistics/rx_packets": "7\n", "statistics/rx_crc_errors": "1\n", "statistics/rx_errors": "2\n",
             "statistics/rx_missed_errors": "3\n", "statistics/rx_dropped": "4\n",
             "statistics/rx_length_errors": "5\n", "statistics/rx_over_errors": "6\n",
             "statistics/rx_fifo_errors": "8\n", "statistics/rx_frame_errors": "9\n", "mtu": "1500\n"}
    (net / "ens16f0" / "statistics").mkdir()
    for name, text in files.items():
        (net / "ens16f0" / name).write_text(text)
    (conf / "ens16f0" / "disable_ipv6").write_text("0\n")
    nic = eth_test.Nic.open("ens16f0", net, conf)
    assert nic.address() == bytes.fromhex("020000aabbcc")
    assert nic.carrier() is True and nic.is_up() is True
    assert nic.stats() == {"rx_packets": 7, "rx_crc_errors": 1, "rx_errors": 2, "rx_missed_errors": 3,
                           "rx_dropped": 4, "rx_length_errors": 5, "rx_over_errors": 6, "rx_fifo_errors": 8,
                           "rx_frame_errors": 9}
    assert nic.mtu() == 1500
    assert nic.ipv6_disabled() is False
    nic.set_ipv6_disabled(True)
    assert nic.ipv6_disabled() is True


def test_candidate_nics_skip_virtual_and_the_card_itself(tmp_path: Path) -> None:
    net = make_net(tmp_path)
    assert eth_test.physical_nics(net) == ["ens16f0", "ens16f1"]
    assert eth_test.physical_nics(net, exclude_pci="0000:03:00.0") == []
    # An interface with an address or a bridge master carries host traffic and is never offered.
    assert eth_test.physical_nics(net, in_use=lambda: {"ens16f0"}) == ["ens16f1"]


def test_interfaces_in_use_reads_addresses_and_bridges(monkeypatch: pytest.MonkeyPatch) -> None:
    out = json.dumps([
        {"ifname": "lo", "addr_info": [{"family": "inet", "scope": "host"}]},
        {"ifname": "eth0", "addr_info": [{"family": "inet", "scope": "global"}]},
        {"ifname": "ens16f0", "addr_info": [{"family": "inet6", "scope": "link"}]},
        {"ifname": "ens16f1", "addr_info": []},
        {"ifname": "enp1s0", "master": "vmbr0", "addr_info": []},
        {"ifname": "eno2", "addr_info": [{"family": "inet6", "scope": "global"}]},
    ])
    monkeypatch.setattr(eth_test.subprocess, "run", lambda *a, **k: subprocess.CompletedProcess(a, 0, out, ""))
    assert INTERFACES_IN_USE() == {"lo", "eth0", "enp1s0", "eno2"}


def test_peer_test_restores_every_nic_setting_when_a_step_fails(setup: Setup,
                                                                 monkeypatch: pytest.MonkeyPatch) -> None:
    nic = FakeNic(setup.card)
    use_fake_nic(setup, nic, monkeypatch)

    def fail_send(count: int, length: int) -> None:
        raise OSError("send failed")

    def fail_down(up: bool) -> None:
        nic.up = up
        nic.events.append(("up", up))
        if not up:
            raise OSError("link down failed")

    nic.send_frames, nic.set_up = fail_send, fail_down
    with pytest.raises(OSError):
        setup.server.api.eth.peer_test(0, "ens16f0", 1, 9000, 10)
    # Even with the first restore failing, the MTU and IPv6 settings come back.
    assert nic.events[-3:] == [("up", False), ("mtu", 1500), ("ipv6_off", False)]
    assert setup.card.read32(CTRL) == 0


def test_interfaces_under_a_vlan_are_not_offered(tmp_path: Path) -> None:
    net = make_net(tmp_path)
    (net / "ens16f0" / "upper_ens16f0.100").symlink_to(tmp_path)
    assert eth_test.physical_nics(net) == ["ens16f1"]


def test_ip_failure_is_reported_as_an_os_error(monkeypatch: pytest.MonkeyPatch) -> None:
    def fail(*args: object, **kwargs: object) -> None:
        raise subprocess.CalledProcessError(1, "ip", stderr="no netlink")
    monkeypatch.setattr(eth_test.subprocess, "run", fail)
    with pytest.raises(OSError, match="no netlink"):
        INTERFACES_IN_USE()
