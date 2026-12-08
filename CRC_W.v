module crc32_avalon (
    input  wire        iClk,
    input  wire        iReset_n,
    input  wire        iChipSelect_n,
    input  wire        iWrite_n,
    input  wire        iRead_n,
    input  wire [1:0]  iAddress,
    input  wire [31:0] iData,
    output reg  [31:0] oData
);

    wire        write_en;
    wire        read_en;
    wire        crc_clear;
    wire        data_valid;
    wire [7:0]  data_byte;
    reg  [31:0] expected_crc;
    wire [31:0] calculated_crc;

    // Tín hiệu Avalon active-low -> chuyển sang active-high nội bộ
    assign write_en   = (~iChipSelect_n) && (~iWrite_n);
    assign read_en    = (~iChipSelect_n) && (~iRead_n);

    // Giải mã ghi theo địa chỉ (2-bit: 2'd0 .. 2'd3)
    assign data_valid = write_en && (iAddress == 2'd0);
    assign crc_clear  = write_en && (iAddress == 2'd1) && iData[0];
    assign data_byte  = iData[7:0];

    crc32 u_crc32 (
        .clk        (iClk),
        .reset_n    (iReset_n),
        .clear      (crc_clear),
        .data_valid (data_valid),
        .data_in    (data_byte),
        .crc_out    (calculated_crc)
    );

    // Ghi expected_crc tại địa chỉ 2'd2 (hoặc chỉnh theo bản đồ thanh ghi của bạn)
    always @(posedge iClk or negedge iReset_n) begin
        if (!iReset_n) begin
            expected_crc <= 32'h00000000;
        end else if (write_en && (iAddress == 2'd2)) begin
            expected_crc <= iData;
        end
    end

    // Đọc dữ liệu trả về oData
    always @(*) begin
        oData = 32'h00000000;
        if (read_en) begin
            case (iAddress)
                2'd0:    oData = calculated_crc;
                2'd1:    oData = expected_crc;
                2'd2:    oData = {31'b0, (calculated_crc == expected_crc)};
                2'd3:    oData = 32'h00000000;
                default: oData = 32'h00000000;
            endcase
        end
    end

endmodule