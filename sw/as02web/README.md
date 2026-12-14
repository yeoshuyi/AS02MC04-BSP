<!-- SPDX-License-Identifier: MIT -->
# as02web: browser interface for the PCIe DMA example

The same functions as the desktop GUI [`sw/as02gui`](../as02gui), served over HTTP for machines without a
display: card identity and link, temperature and supplies (refreshed every second), the four user LEDs, and a
DMA throughput test with read-back check. It needs only the Python standard library and `libas02dma`.

## Run

```bash
make -C sw/as02dma                                  # builds libas02dma.so
sw/as02web/as02web.py --mock                        # try it without hardware
sudo sw/as02web/as02web.py                          # first card bound to vfio-pci, on 127.0.0.1:8402
sudo sw/as02web/as02web.py --host 100.64.0.1        # listen on a VPN address instead
```

It prints the address to open, with a random access token:

```text
as02web: 0000:01:00.0 at http://127.0.0.1:8402/?token=Qm8w...
```

The page controls hardware, so every request needs that token (`--token` sets a fixed one). Listen on
`127.0.0.1` and use an SSH tunnel (`ssh -L 8402:127.0.0.1:8402 <host>`), or on a VPN address. Avoid
`0.0.0.0` on a shared network: the traffic is plain HTTP.

The card must be bound to `vfio-pci`; see [sw/as02dma/README.md](../as02dma/README.md#using-it-with-the-card).
In VFIO no-IOMMU mode the server must run as root.

## API

All endpoints take the token in an `X-Token` header (or `?token=`) and answer JSON.

| Request | Body | Answer |
|---|---|---|
| `GET /api/status` | | `device`, `identity_ok`, `version`, `link_up`, `leds`, `sysmon` (°C, V) |
| `POST /api/leds` | `{"value": 0..15}` | `{"leds": n}` |
| `POST /api/dma` | `{"bytes": 1..524288}` | `to_card_mbps`, `from_card_mbps`, `verified` (16 rounds each way) |

A missing or wrong token gives 403, a bad value 400, and a driver error 503 with an `error` message.

## Tests

`make test-sw` runs `sw/tests/test_as02web.py` against the mock card.
