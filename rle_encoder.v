`timescale 1ns/1ps
// Byte-stream RLE. Wire format: count (1..255), value, repeated.
// in_last closes a nonempty block; out_last marks its final value byte.
// All transfers occur only on valid && ready. Hold input while stalled.
module rle_encoder (
    input wire clk, input wire rst_n,
    input wire in_valid, output wire in_ready,
    input wire [7:0] in_data, input wire in_last,
    output wire out_valid, input wire out_ready,
    output wire [7:0] out_data, output wire out_last,
    output wire busy, output reg [31:0] cycle_cnt
);
    localparam EMPTY=2'd0, RUN=2'd1, COUNT=2'd2, VALUE=2'd3;
    reg [1:0] state;
    reg [7:0] run_value, run_count, emit_value, emit_count;
    reg pending_last, emit_last;
    assign in_ready = (state == EMPTY || state == RUN);
    assign out_valid = (state == COUNT || state == VALUE);
    assign out_data = (state == COUNT) ? emit_count : emit_value;
    assign out_last = (state == VALUE) && emit_last;
    assign busy = (state != EMPTY);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= EMPTY; run_value <= 0; run_count <= 0;
            emit_value <= 0; emit_count <= 0;
            pending_last <= 0; emit_last <= 0; cycle_cnt <= 0;
        end else begin
            // Cycles after first accepted input, including final output handshake.
            if (state == EMPTY && in_valid) cycle_cnt <= 0;
            else if (busy) cycle_cnt <= cycle_cnt + 1'b1;
            case (state)
                EMPTY: if (in_valid && in_ready) begin
                    run_value <= in_data; run_count <= 1;
                    pending_last <= 0;
                    if (in_last) begin
                        emit_value <= in_data; emit_count <= 1;
                        emit_last <= 1; state <= COUNT;
                    end else state <= RUN;
                end
                RUN: if (in_valid && in_ready) begin
                    if (in_data == run_value && run_count != 8'd255) begin
                        run_count <= run_count + 1'b1;
                        if (in_last) begin
                            emit_value <= run_value;
                            emit_count <= run_count + 1'b1;
                            emit_last <= 1; state <= COUNT;
                        end
                    end else begin
                        // Keep the new byte while emitting the preceding run.
                        emit_value <= run_value; emit_count <= run_count;
                        emit_last <= 0;
                        run_value <= in_data; run_count <= 1;
                        pending_last <= in_last; state <= COUNT;
                    end
                end
                COUNT: if (out_ready) state <= VALUE;
                VALUE: if (out_ready) begin
                    if (emit_last) begin
                        pending_last <= 0; state <= EMPTY;
                    end else if (pending_last) begin
                        emit_value <= run_value; emit_count <= run_count;
                        emit_last <= 1; pending_last <= 0; state <= COUNT;
                    end else state <= RUN;
                end
                default: state <= EMPTY;
            endcase
        end
    end
endmodule
