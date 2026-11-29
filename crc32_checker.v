// CRC checker wrapper.
// Feed the received/decompressed bytes with data_valid.
// Pulse check_en after the final byte; match is asserted when CRC matches.

module crc32_checker (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        clear,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    input  wire [31:0] expected_crc,
    input  wire        check_en,
    output reg         match,
    output reg         check_done,
    output wire [31:0] calculated_crc
);

    crc32 u_crc32 (
        .clk(clk),
        .reset_n(reset_n),
        .clear(clear),
        .data_valid(data_valid),
        .data_in(data_in),
        .crc_out(calculated_crc)
    );

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            match     <= 1'b0;
            check_done <= 1'b0;
        end else begin
            check_done <= 1'b0;
            if (clear) begin
                match <= 1'b0;
            end else if (check_en) begin
                match <= (calculated_crc == expected_crc);
                check_done <= 1'b1;
            end
        end
    end

endmodule
