// SPDX-License-Identifier: MIT
// Copyright (c) 2026 AS02MC04-BSP contributors
//
// I2C master, byte level, with clock stretching. One operation per handshake on op_valid/op_ready:
//   OP_START  (repeated) start condition
//   OP_STOP   stop condition
//   OP_WRITE  send op_data, then res_ack = 1 if the target acknowledged
//   OP_READ   receive res_data, then acknowledge it if op_ack = 1 (0 = NACK, for the last byte)
// res_valid pulses when the operation is complete. The bus outputs are open drain: drive the pin
// low while *_drive_low is 1, release it otherwise; the pins need pull-ups.

`default_nettype none

module bsp_i2c_master #(
    parameter int unsigned CLK_HZ = 100_000_000,
    parameter int unsigned I2C_HZ = 100_000
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [1:0]  op,
    input  wire  [7:0]  op_data,
    input  wire         op_ack,
    input  wire         op_valid,
    output logic        op_ready,

    output logic [7:0]  res_data,
    output logic        res_ack,
    output logic        res_valid,

    input  wire         scl_i,
    input  wire         sda_i,
    output logic        scl_drive_low,
    output logic        sda_drive_low
);

    if (I2C_HZ == 0 || CLK_HZ < 4 * I2C_HZ) begin : g_bad_rate
        $error("bsp_i2c_master: CLK_HZ must be at least 4 * I2C_HZ");
    end

    localparam logic [1:0] OP_START = 2'd0;
    localparam logic [1:0] OP_STOP  = 2'd1;
    localparam logic [1:0] OP_WRITE = 2'd2;

    // Each SCL period is four quarter steps; every step lasts QUARTER clock cycles.
    localparam int unsigned QUARTER = CLK_HZ / (4 * I2C_HZ);
    localparam int unsigned CNT_W   = $clog2(QUARTER + 1);

    (* ASYNC_REG = "TRUE" *) logic [1:0] scl_sync, sda_sync;
    wire scl = scl_sync[1];
    wire sda = sda_sync[1];

    logic             busy;
    logic [1:0]       cur_op;
    logic [1:0]       step;
    logic [3:0]       bit_n;
    logic [8:0]       tx_bits;   // MSB first: 8 data bits, then the acknowledge bit (1 = release)
    logic [8:0]       rx_bits;
    logic [CNT_W-1:0] cnt;

    assign op_ready = !busy;

    always_ff @(posedge clk) begin
        scl_sync  <= {scl_sync[0], scl_i};
        sda_sync  <= {sda_sync[0], sda_i};
        res_valid <= 1'b0;

        if (!busy) begin
            if (op_valid) begin
                busy    <= 1'b1;
                cur_op  <= op;
                step    <= 2'd0;
                bit_n   <= '0;
                tx_bits <= op == OP_WRITE ? {op_data, 1'b1} : {8'hFF, !op_ack};
                cnt     <= CNT_W'(QUARTER - 1);
            end
        end else if (cnt != '0) begin
            cnt <= cnt - 1'b1;
        end else begin
            cnt  <= CNT_W'(QUARTER - 1);
            step <= step + 1'b1;
            case (step)
                2'd0: case (cur_op)
                    OP_START: sda_drive_low <= 1'b0;
                    OP_STOP:  sda_drive_low <= 1'b1;
                    default:  sda_drive_low <= !tx_bits[8];
                endcase
                2'd1: scl_drive_low <= 1'b0;
                2'd2: begin
                    if (!scl) begin
                        step <= step;                 // the target is stretching the clock
                    end else case (cur_op)
                        OP_START: sda_drive_low <= 1'b1;
                        OP_STOP:  sda_drive_low <= 1'b0;
                        default:  rx_bits       <= {rx_bits[7:0], sda};
                    endcase
                end
                default: begin
                    if (cur_op != OP_STOP) scl_drive_low <= 1'b1;
                    tx_bits <= {tx_bits[7:0], 1'b1};
                    if (cur_op == OP_START || cur_op == OP_STOP || bit_n == 4'd8) begin
                        busy      <= 1'b0;
                        res_valid <= 1'b1;
                    end else begin
                        bit_n <= bit_n + 1'b1;
                    end
                end
            endcase
        end

        if (rst) begin
            busy          <= 1'b0;
            res_valid     <= 1'b0;
            scl_drive_low <= 1'b0;
            sda_drive_low <= 1'b0;
        end
    end

    assign res_data = rx_bits[8:1];
    assign res_ack  = !rx_bits[0];

endmodule

`default_nettype wire
