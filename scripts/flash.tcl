# SPDX-License-Identifier: MIT
# Copyright (c) 2026 AS02MC04-BSP contributors
#
# QSPI configuration flash (Micron MT25QU256, 32 MiB, 1.8 V) access over JTAG.
#
#   vivado -mode batch -source scripts/flash.tcl -tclargs backup  <out.bin>
#       Read the whole flash into <out.bin> (read-only; the FPGA is temporarily reconfigured
#       with Vivado's indirect-programming bitstream).
#   vivado -mode batch -source scripts/flash.tcl -tclargs program <image.mcs|bin> <backup.bin>
#       Erase the sectors covered by the image, program and verify. Refuses to run unless
#       <backup.bin> exists and is a full 32 MiB backup, so the factory image can always be restored.
#   vivado -mode batch -source scripts/flash.tcl -tclargs restore <backup.bin> <backup.bin>
#       Same as program, for a full-flash backup (erases the whole device).
#   vivado -mode batch -source scripts/flash.tcl -tclargs boot
#       Reconfigure the FPGA from flash (JTAG JPROGRAM, same as pulsing PROGRAM_B) and report
#       DONE, boot status and USR_ACCESS.
#
# The FPGA's volatile configuration is lost by every mode except boot (which reloads from flash).

source [file join [file dirname [info script]] tcl as02mc04_hw.tcl]

namespace eval bsp::flash {
    variable part  mt25qu256-spi-x1_x2_x4
    variable bytes [expr {32 * 1024 * 1024}]
}

proc bsp::flash::open_cfgmem {dev} {
    variable part
    set cfg [create_hw_cfgmem -hw_device $dev -mem_dev [lindex [get_cfgmem_parts $part] 0]]
    set_property PROGRAM.BLANK_CHECK 0 $cfg
    set_property PROGRAM.ERASE 0 $cfg
    set_property PROGRAM.CFG_PROGRAM 0 $cfg
    set_property PROGRAM.VERIFY 0 $cfg
    set_property PROGRAM.CHECKSUM 0 $cfg
    # Load Vivado's indirect-programming bitstream (JTAG -> SPI bridge) into the FPGA.
    create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
    program_hw_devices $dev
    bsp::refresh_device $dev
    return $cfg
}

proc bsp::flash::check_backup {path} {
    variable bytes
    if {![file exists $path]} { bsp::die "backup '$path' not found; run 'backup' first" }
    if {[file size $path] != $bytes} { bsp::die "backup '$path' is [file size $path] bytes, expected $bytes (full flash)" }
}

proc bsp::flash::status {dev} {
    foreach {label reg} {
        "DONE pin"        {CONFIG_STATUS.BIT[14]_DONE_PIN}
        "CRC error"       {CONFIG_STATUS.BIT[00]_CRC_ERROR}
        "BOOT_STATUS"     BOOT_STATUS
        "Boot fallback"   {BOOT_STATUS.BIT[01]_0_FALLBACK}
        "USR_ACCESS"      USR_ACCESS
        "WBSTAR"          WBSTAR
    } {
        puts [format "INFO: %-14s %s" $label [get_property REGISTER.$reg $dev]]
    }
}

set mode   [lindex $argv 0]
set file   [lindex $argv 1]
set backup [lindex $argv 2]

# Check the arguments and files before touching the board: every mode but boot reconfigures the FPGA.
switch -- $mode {
    backup {
        if {$file eq ""} { bsp::die "usage: backup <out.bin>" }
        if {[file exists $file]} { bsp::die "'$file' exists; refusing to overwrite a backup" }
    }
    program - restore {
        if {$file eq "" || $backup eq ""} { bsp::die "usage: $mode <image.mcs|bin> <backup.bin>" }
        if {![file exists $file]} { bsp::die "image '$file' not found" }
        bsp::flash::check_backup $backup
    }
    boot {}
    default { bsp::die "usage: flash.tcl backup|program|restore|boot ..." }
}

set dev [bsp::open_board]

switch -- $mode {
    backup {
        set cfg [bsp::flash::open_cfgmem $dev]
        set t0 [clock seconds]
        readback_hw_cfgmem -hw_cfgmem $cfg -all -format bin -file $file
        bsp::log "read [file size $file] bytes in [expr {[clock seconds] - $t0}] s -> $file"
        bsp::flash::check_backup $file
        puts "PASS: backup"
    }
    program - restore {
        set cfg [bsp::flash::open_cfgmem $dev]
        set_property PROGRAM.FILES [list [file normalize $file]] $cfg
        set_property PROGRAM.ADDRESS_RANGE [expr {$mode eq "restore" ? "entire_device" : "use_file"}] $cfg
        set_property PROGRAM.UNUSED_PIN_TERMINATION pull-none $cfg
        set_property PROGRAM.ERASE 1 $cfg
        set_property PROGRAM.CFG_PROGRAM 1 $cfg
        set_property PROGRAM.VERIFY 1 $cfg
        set t0 [clock seconds]
        program_hw_cfgmem -hw_cfgmem $cfg
        bsp::log "erase + program + verify of [file tail $file] took [expr {[clock seconds] - $t0}] s"
        puts "PASS: $mode (verified). Run 'boot' or power-cycle to load the new image."
    }
    boot {
        boot_hw_device $dev
        after 3000
        bsp::refresh_device $dev
        bsp::flash::status $dev
        # BSP example designs carry a JTAG-to-AXI master with ID at 0x00; read it if present.
        set axi [lindex [get_hw_axis -quiet] 0]
        if {$axi ne ""} {
            reset_hw_axi $axi
            foreach {name addr} {ID 0x00000000 FREQ_SFP 0x0000001C} {
                set t [create_hw_axi_txn -force boot_rd $axi -address $addr -type read]
                # Informational only, but never print the DATA of a transaction that failed.
                set value [expr {[catch {run_hw_axi $t}] ? "unreadable" : "0x[get_property DATA $t]"}]
                puts [format "INFO: %-14s %s" "AXI $name" $value]
            }
        }
        if {[get_property {REGISTER.CONFIG_STATUS.BIT[14]_DONE_PIN} $dev] ne "1"} {
            puts "FAIL: DONE low after boot from flash"
            exit 1
        }
        puts "PASS: boot"
    }
}
bsp::close_board
