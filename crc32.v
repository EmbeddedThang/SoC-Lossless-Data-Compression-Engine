// CRC-32/ISO-HDLC (commonly called CRC-32 IEEE)
// Reflected polynomial: 0xEDB88320
// Initial value: 0xFFFFFFFF, final XOR: 0xFFFFFFFF
// One byte is processed whenever data_valid is high.

module crc32 (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        clear,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    output wire [31:0] crc_out
);

    reg [31:0] crc_reg;
    reg [31:0] crc_next;
    integer i;

    always @* begin
        crc_next = crc_reg ^ {24'b0, data_in};
        for (i = 0; i < 8; i = i + 1) begin
            if (crc_next[0])
                crc_next = (crc_next >> 1) ^ 32'hEDB88320;
            else
                crc_next = crc_next >> 1;
        end
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            crc_reg <= 32'hFFFFFFFF;
        else if (clear)
            crc_reg <= 32'hFFFFFFFF;
        else if (data_valid)
            crc_reg <= crc_next;
    end

    assign crc_out = ~crc_reg;

endmodule
