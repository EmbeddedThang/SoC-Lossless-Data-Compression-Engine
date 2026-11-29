// Simple Avalon-MM CRC-32 peripheral for Platform Designer / Qsys.
// Word-addressed register map:
// 0 DATA      write [7:0] to append one byte
// 1 CONTROL   write bit 0 = 1 to reset CRC accumulator
// 2 RESULT    read finalized CRC-32
// 3 EXPECTED  write expected CRC-32 value
// 4 STATUS    read bit 0 = (RESULT == EXPECTED)
//
// The CRC core samples DATA and CONTROL writes on the same clock edge.
// One DATA write appends exactly one byte.

module crc32_avalon (
    input  wire        clk,
    input  wire        reset_n,
    input  wire [2:0]  address,
    input  wire        read,
    input  wire        write,
    input  wire [31:0] writedata,
    output reg  [31:0] readdata
);

    wire       crc_clear;
    wire       data_valid;
    wire [7:0] data_byte;
    reg [31:0] expected_crc;
    wire [31:0] calculated_crc;

    assign crc_clear  = write && (address == 3'd1) && writedata[0];
    assign data_valid = write && (address == 3'd0);
    assign data_byte  = writedata[7:0];

    crc32 u_crc32 (
        .clk(clk),
        .reset_n(reset_n),
        .clear(crc_clear),
        .data_valid(data_valid),
        .data_in(data_byte),
        .crc_out(calculated_crc)
    );

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            expected_crc <= 32'h00000000;
        else if (write && (address == 3'd3))
            expected_crc <= writedata;
    end

    always @* begin
        readdata = 32'h00000000;
        if (read) begin
            case (address)
                3'd2: readdata = calculated_crc;
                3'd3: readdata = expected_crc;
                3'd4: readdata = {31'b0, (calculated_crc == expected_crc)};
                default: readdata = 32'h00000000;
            endcase
        end
    end

endmodule
