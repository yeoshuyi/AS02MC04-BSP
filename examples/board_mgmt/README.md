<!-- SPDX-License-Identifier: MIT -->
# board_mgmt: on-chip memory, I2C EEPROMs and SYSMON over AXI

Three board management functions, all driven from Vivado over JTAG:

- **On-chip memory.** The AS02MC04 has no DRAM. This example maps 512 KiB of UltraRAM (32 of the 48 URAM
  blocks) as an AXI4 slave, the largest single memory on the device.
- **I2C.** A read-only I2C engine reaches four buses: the local I2C bus (FRU EEPROM), the PCIe-edge SMBus,
  and the two SFP cages.
- **SYSMON.** SYSMONE4 is read over AXI4-Lite through a DRP bridge: die temperature, VCCINT, VCCAUX,
  VCCBRAM and the 3.3 V VCCO of banks 86/87.

```
 jtag_axi_full ─AXI4─▶ bsp_axi4_ram (512 KiB UltraRAM)                      0x0000_0000
 jtag_axi_lite ─AXI4-Lite─▶ bsp_axil_demux ─▶ board_mgmt_regs               0x0000
                                           ├─▶ bsp_axil_i2c_reader ─▶ 4 I2C buses   0x1000
                                           └─▶ bsp_axil_drp ─▶ SYSMONE4      0x2000
```

| Module | Role |
|---|---|
| [`bsp_axi4_ram`](../../lib/rtl/bsp_axi4_ram.sv) | AXI4 RAM slave, `RAM_STYLE` "block" or "ultra" |
| [`bsp_axil_demux`](../../lib/rtl/bsp_axil_demux.sv) | AXI4-Lite 1-to-N address decoder, DECERR outside the windows |
| [`bsp_axil_i2c_reader`](../../lib/rtl/bsp_axil_i2c_reader.sv) / [`bsp_i2c_master`](../../lib/rtl/bsp_i2c_master.sv) | I2C reads of up to 256 bytes, 0–2 pointer bytes, clock stretching with a 25 ms timeout; register map in the file header |
| [`bsp_axil_drp`](../../lib/rtl/bsp_axil_drp.sv) | AXI4-Lite to DRP, with a timeout (SLVERR) |
| [`board_mgmt_regs`](rtl/board_mgmt_regs.sv) | ID, scratch, LEDs, SFP sideband status |

## Build and test

```bash
make                         # -> build/as02mc04_board_mgmt.bit
make -C ../../tests eeprom   # scan both board buses, read each EEPROM twice, check SFP module presence
make -C ../../tests mem      # write and read back all 512 KiB, two patterns
make -C ../../tests sysmon   # SYSMON over AXI vs Vivado's own JTAG reading
```

## What is on the I2C buses

These are the results from our board (see [`docs/evidence/m8_eeprom.log`](../../docs/evidence/m8_eeprom.log)):

| Bus | Pins | Device found | Notes |
|---|---|---|---|
| 0 local I2C | J14/J15 | 0x51 | 24Cxx EEPROM ("FPGA_FRU" on the schematic), blank (all 0xFF) on our board |
| 1 SMBus | G9/G10 | 0x50 | 24Cxx EEPROM ("SYS_FRU"), programmed. The PCA9535 at 0x20 that other sources list did not answer |
| 2, 3 SFP | C13/C14, D10/D11 | module at 0x50/0x51 | only when a module is fitted |

The engine can't write device contents. The only bytes it sends after an address are the 0–2 pointer
bytes that select where a read starts. One exception: on a 24Cxx with 1-byte addressing, a 2-byte pointer
stores its second byte as data. So `tests/board_mgmt.tcl` uses a 1-byte pointer first, and switches to a
2-byte pointer only when the two reads disagree (which shows the part ignored the 1-byte pointer).

## Notes

- **SYSMON scale.** Supplies use 3 V full scale, VUSER inputs on HD banks use 6 V full scale, and the
  temperature uses the on-chip reference (UG580). `tests/board_mgmt.tcl` shows the conversions.
- **SYSMON over JTAG.** Vivado can read SYSMON over JTAG at the same time (`get_hw_sysmons`). The test
  uses that path as a reference for the AXI readings.
- **JTAG throughput.** About 100 KiB/s each way. JTAG-to-AXI is for bring-up and test, not bulk transfer.
