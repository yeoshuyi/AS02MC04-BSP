// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// AXI4-Lite I2C read engine for EEPROMs, SFP module memory and register-based devices.
// It only ever writes the 0..2 address bytes that set a device's read pointer, so device contents
// cannot be changed through it. One transaction reads up to 256 bytes:
//   START, dev+W, address bytes, repeated START, dev+R, LENGTH bytes (last one NACKed), STOP
// With ADDR_BYTES = 0 it is a plain read from the current pointer. Register map (32-bit words):
//   0x00 CONTROL  W   [0] go; [5:4] ADDR_BYTES (0..2); [11:8] bus number (< BUSES; a bus the
//                     instance does not have ends at once with done and no acknowledge)
//   0x04 STATUS   R   [0] busy, [1] done, [2] no acknowledge, [3] clock-stretch timeout: a target
//                     held SCL low for longer than STRETCH_US (default 25 ms). Bits 2 and 3 mean the
//                     transaction was abandoned.
//   0x08 DEVICE   RW  [6:0] 7-bit device address
//   0x0C ADDRESS  RW  [15:0] first byte address
//   0x10 LENGTH   RW  [8:0] bytes to read, 1..256
//   0x400..0x4FF  R   read data, byte n at 0x400 + n (four bytes per word, little-endian)
// Writes to CONTROL, DEVICE, ADDRESS and LENGTH are ignored while a transaction is busy.

`default_nettype none

module bsp_axil_i2c_reader #(
    parameter int unsigned BUSES  = 1,
    parameter int unsigned CLK_HZ = 100_000_000,
    parameter int unsigned I2C_HZ = 100_000,
    parameter int unsigned STRETCH_US = 25_000
) (
    input  wire               clk,
    input  wire               rst,

    input  wire  [11:0]       s_axil_awaddr,
    input  wire               s_axil_awvalid,
    output logic              s_axil_awready,
    input  wire  [31:0]       s_axil_wdata,
    input  wire  [3:0]        s_axil_wstrb,
    input  wire               s_axil_wvalid,
    output logic              s_axil_wready,
    output logic [1:0]        s_axil_bresp,
    output logic              s_axil_bvalid,
    input  wire               s_axil_bready,
    input  wire  [11:0]       s_axil_araddr,
    input  wire               s_axil_arvalid,
    output logic              s_axil_arready,
    output logic [31:0]       s_axil_rdata,
    output logic [1:0]        s_axil_rresp,
    output logic              s_axil_rvalid,
    input  wire               s_axil_rready,

    input  wire  [BUSES-1:0]  scl_i,
    input  wire  [BUSES-1:0]  sda_i,
    output logic [BUSES-1:0]  scl_drive_low,
    output logic [BUSES-1:0]  sda_drive_low
);

    if (BUSES < 1 || BUSES > 16) begin : g_bad_buses
        $error("bsp_axil_i2c_reader: BUSES must be 1 to 16 (CONTROL has a 4-bit bus number)");
    end

    localparam logic [1:0] OP_START = 2'd0, OP_STOP = 2'd1, OP_WRITE = 2'd2, OP_READ = 2'd3;
    localparam int unsigned BUS_W = BUSES > 1 ? $clog2(BUSES) : 1;

    // ------------------------------------------------------------------ registers
    logic [6:0]       device;
    logic [15:0]      address;
    logic [8:0]       length;
    logic [1:0]       addr_bytes;
    logic [BUS_W-1:0] bus;
    logic             busy, done, nack, timeout;
    logic             go;
    logic             bus_missing;   // the last go named a bus this instance does not have

    logic [31:0] buffer [64];   // read data, four bytes per word
    logic [31:0] buffer_rdata;

    // Reads take two cycles so the data buffer can be a block or distributed RAM with a registered output.
    logic        s_axil_arvalid_d;
    logic [11:0] read_addr;

    wire do_write = s_axil_awvalid && s_axil_wvalid && !s_axil_bvalid;
    assign s_axil_awready = do_write;
    assign s_axil_wready  = do_write;
    assign s_axil_bresp   = 2'b00;
    assign s_axil_arready = !s_axil_rvalid && !s_axil_arvalid_d;
    assign s_axil_rresp   = 2'b00;

    always_ff @(posedge clk) begin
        go <= 1'b0;
        if (s_axil_bvalid && s_axil_bready) s_axil_bvalid <= 1'b0;
        if (do_write) begin
            s_axil_bvalid <= 1'b1;
            if (s_axil_wstrb == 4'hF) begin
                // The sequencer reads the setup registers throughout a transaction, so they only
                // change while it is idle.
                if (!busy && !go) case (s_axil_awaddr)
                    12'h000: begin
                        go          <= s_axil_wdata[0];
                        addr_bytes  <= s_axil_wdata[5:4] > 2'd2 ? 2'd2 : s_axil_wdata[5:4];
                        bus_missing <= 32'(s_axil_wdata[11:8]) >= BUSES;
                        if (32'(s_axil_wdata[11:8]) < BUSES) bus <= BUS_W'(s_axil_wdata[11:8]);
                    end
                    12'h008: device  <= s_axil_wdata[6:0];
                    12'h00C: address <= s_axil_wdata[15:0];
                    12'h010: length  <= s_axil_wdata[8:0] == '0 ? 9'd1 :
                                        (s_axil_wdata[8:0] > 9'd256 ? 9'd256 : s_axil_wdata[8:0]);
                    default: ;
                endcase
            end
        end

        buffer_rdata     <= buffer[s_axil_araddr[7:2]];
        s_axil_arvalid_d <= s_axil_arvalid && s_axil_arready;
        if (s_axil_arvalid && s_axil_arready) read_addr <= s_axil_araddr;
        if (s_axil_rvalid && s_axil_rready) s_axil_rvalid <= 1'b0;
        if (s_axil_arvalid_d) begin
            s_axil_rvalid <= 1'b1;
            case (read_addr)
                12'h004: s_axil_rdata <= {28'd0, timeout, nack, done, busy};
                12'h008: s_axil_rdata <= {25'd0, device};
                12'h00C: s_axil_rdata <= {16'd0, address};
                12'h010: s_axil_rdata <= {23'd0, length};
                default: s_axil_rdata <= read_addr[11:8] == 4'h4 ? buffer_rdata : '0;
            endcase
        end

        if (rst) begin
            go               <= 1'b0;
            s_axil_bvalid    <= 1'b0;
            s_axil_rvalid    <= 1'b0;
            s_axil_arvalid_d <= 1'b0;
            device           <= '0;
            address          <= '0;
            length           <= 9'd1;
            addr_bytes       <= '0;
            bus              <= '0;
            bus_missing      <= 1'b0;
        end
    end

    // ------------------------------------------------------------------ transaction sequencer
    typedef enum logic [3:0] {
        S_IDLE, S_RECOVER, S_START, S_DEV_W, S_ADDR, S_RESTART, S_DEV_R, S_READ, S_STOP
    } state_t;
    state_t state;

    logic [1:0] op;
    logic [7:0] op_data;
    logic       op_ack, op_valid, op_ready;
    logic [7:0] res_data;
    logic       res_ack, res_valid, res_timeout;
    logic       waiting;          // an operation was issued and its result is pending
    // After a timeout the target was abandoned mid-byte. The next transaction on that bus starts with a
    // STOP, which returns a target that has released SDA to its idle state. A target still driving SDA
    // low would need a bus clear (UM10204 3.1.16), which this read-only engine does not do.
    logic [BUSES-1:0] recover;  // per bus: send a STOP before the next transaction
    logic [1:0] addr_left;
    logic [8:0] count;            // bytes received

    always_comb begin
        op      = OP_STOP;
        op_data = '0;
        op_ack  = 1'b0;
        case (state)
            S_START, S_RESTART: op = OP_START;
            S_DEV_W: begin op = OP_WRITE; op_data = {device, 1'b0}; end
            S_ADDR:  begin op = OP_WRITE; op_data = addr_left == 2'd2 ? address[15:8] : address[7:0]; end
            S_DEV_R: begin op = OP_WRITE; op_data = {device, 1'b1}; end
            S_READ:  begin op = OP_READ;  op_ack  = count != length - 1'b1; end
            default: ;
        endcase
    end
    assign op_valid = state != S_IDLE && !waiting;

    always_ff @(posedge clk) begin
        if (op_valid && op_ready) waiting <= 1'b1;
        if (go && bus_missing) begin
            done    <= 1'b1;
            nack    <= 1'b1;
            timeout <= 1'b0;
        end else if (go) begin
            state     <= recover[bus] ? S_RECOVER : S_START;
            busy      <= 1'b1;
            done      <= 1'b0;
            nack      <= 1'b0;
            timeout   <= 1'b0;
            count     <= '0;
            addr_left <= addr_bytes;
        end else if (res_valid && res_timeout) begin
            waiting <= 1'b0;            // the master has already released the bus; no STOP possible
            state   <= S_IDLE;
            busy    <= 1'b0;
            done    <= 1'b1;
            timeout <= 1'b1;
            recover[bus] <= 1'b1;
        end else if (res_valid) begin
            waiting <= 1'b0;
            case (state)
                S_RECOVER: begin
                    state   <= S_START;
                    recover[bus] <= 1'b0;
                end
                S_START:   state <= addr_left != '0 ? S_DEV_W : S_DEV_R;
                S_DEV_W:   state <= res_ack ? S_ADDR : S_STOP;
                S_ADDR: begin
                    addr_left <= addr_left - 1'b1;
                    if (!res_ack)               state <= S_STOP;
                    else if (addr_left == 2'd1) state <= S_RESTART;
                end
                S_RESTART: state <= S_DEV_R;
                S_DEV_R:   state <= res_ack ? S_READ : S_STOP;
                S_READ: begin
                    buffer[count[7:2]][8*count[1:0] +: 8] <= res_data;
                    count <= count + 1'b1;
                    if (count == length - 1'b1) state <= S_STOP;
                end
                default: begin
                    state <= S_IDLE;
                    busy  <= 1'b0;
                    done  <= 1'b1;
                end
            endcase
            if ((state == S_DEV_W || state == S_ADDR || state == S_DEV_R) && !res_ack) nack <= 1'b1;
        end
        if (rst) begin
            state   <= S_IDLE;
            waiting <= 1'b0;
            busy    <= 1'b0;
            done    <= 1'b0;
            nack    <= 1'b0;
            timeout <= 1'b0;
            recover <= '0;
        end
    end

    // ------------------------------------------------------------------ bus engine and bus select
    logic scl_low, sda_low;

    bsp_i2c_master #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .STRETCH_US(STRETCH_US)) master_i (
        .clk(clk), .rst(rst),
        .op(op), .op_data(op_data), .op_ack(op_ack), .op_valid(op_valid), .op_ready(op_ready),
        .res_data(res_data), .res_ack(res_ack), .res_valid(res_valid), .res_timeout(res_timeout),
        .scl_i(scl_i[bus]), .sda_i(sda_i[bus]), .scl_drive_low(scl_low), .sda_drive_low(sda_low)
    );

    always_comb begin
        scl_drive_low = '0;
        sda_drive_low = '0;
        scl_drive_low[bus] = scl_low;
        sda_drive_low[bus] = sda_low;
    end

endmodule

`default_nettype wire
