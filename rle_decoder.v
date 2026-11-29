`timescale 1ns/1ps
// Inverse of rle_encoder: count,value pairs -> original bytes.
// Malformed block: zero count or in_last on count; discard through in_last.
// error stays asserted until the first byte of the next block is accepted.
module rle_decoder (
    input wire clk, input wire rst_n,
    input wire in_valid, output wire in_ready,
    input wire [7:0] in_data, input wire in_last,
    output wire out_valid, input wire out_ready,
    output wire [7:0] out_data, output wire out_last,
    output wire busy, output reg error, output reg [31:0] cycle_cnt
);
    localparam COUNT=2'd0, VALUE=2'd1, EMIT=2'd2, DROP=2'd3;
    reg [1:0] state;
    reg [7:0] remaining, value;
    reg pair_last, active;
    assign in_ready = (state == COUNT || state == VALUE || state == DROP);
    assign out_valid = (state == EMIT);
    assign out_data = value;
    assign out_last = (state == EMIT && remaining == 1 && pair_last);
    assign busy = active;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= COUNT; remaining <= 0; value <= 0;
            pair_last <= 0; active <= 0; error <= 0; cycle_cnt <= 0;
        end else begin
            if (!active && in_valid && in_ready) cycle_cnt <= 0;
            else if (active) cycle_cnt <= cycle_cnt + 1'b1;
            case (state)
                COUNT: if (in_valid && in_ready) begin
                    if (!active) error <= 0;
                    active <= 1;
                    if (in_data == 0 || in_last) begin
                        error <= 1;
                        if (in_last) begin active <= 0; state <= COUNT; end
                        else state <= DROP;
                    end else begin remaining <= in_data; state <= VALUE; end
                end
                VALUE: if (in_valid && in_ready) begin
                    value <= in_data; pair_last <= in_last; state <= EMIT;
                end
                EMIT: if (out_ready) begin
                    if (remaining == 1) begin
                        state <= COUNT;
                        if (pair_last) active <= 0;
                    end else remaining <= remaining - 1'b1;
                end
                DROP: if (in_valid && in_ready && in_last) begin
                    state <= COUNT; active <= 0;
                end
                default: begin state <= COUNT; active <= 0; end
            endcase
        end
    end
endmodule
