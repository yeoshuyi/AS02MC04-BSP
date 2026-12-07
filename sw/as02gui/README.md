<!-- SPDX-License-Identifier: MIT -->
# as02gui: desktop GUI for the PCIe DMA example

A small Tk window over the kernel-bypass driver [`sw/as02dma`](../as02dma). It shows the card's identity and
link, refreshes temperature and supplies every second, toggles the four user LEDs, and runs a DMA
throughput test with read-back verification.

![as02gui running against the mock card](screenshot.png)

*Running with `--mock`: the throughput numbers are host memory copies, not PCIe.*

## Run

```bash
sudo apt install python3-tk                 # Tk for Python, if not installed
make -C sw/as02dma                          # builds libas02dma.so, which the GUI loads
sw/as02gui/as02gui.py --mock                # try it without hardware
sw/as02gui/as02gui.py                       # the first card bound to vfio-pci
sw/as02gui/as02gui.py --device 0000:01:00.0
```

The card must be bound to `vfio-pci`, and the user needs access to its `/dev/vfio` group; see
[sw/as02dma/README.md](../as02dma/README.md#using-it-with-the-card). The status line turns red above 85 °C.

The GUI uses the Python binding in [`sw/as02dma/python/as02dma.py`](../as02dma/python/as02dma.py), which also
works on its own in scripts:

```python
from as02dma import Card
with Card.open() as card:
    print(card.sysmon())
    card.dma_write(0, b"hello")
```

## Tests

`make test-sw` (from the repository root) runs the library tests, then the binding and GUI tests against the
mock card. The GUI tests run under `xvfb-run` when there is no display.
