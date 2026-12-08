//============================================================================
// lz77_packer.v  -  Đóng gói luồng token LZ77 thành luồng BYTE
//
// ĐỊNH DẠNG BYTE (kiểu LZSS, mỗi block độc lập)
//   Dữ liệu chia thành các NHÓM tối đa 8 token. Mỗi nhóm gồm:
//     [byte cờ] [dữ liệu của từng token, theo thứ tự]
//   Byte cờ: bit i (i = 0 là bit thấp nhất) = 0 -> token thứ i là LITERAL
//                                            = 1 -> token thứ i là MATCH
//   LITERAL : 1 byte  = giá trị byte
//   MATCH   : 3 byte  = [length - 3] [distance[7:0]] [distance[15:8]]
//             (length 3..258 -> length-3 nằm gọn trong 1 byte)
//   Nhóm cuối của block có thể ít hơn 8 token (bit cờ thừa = 0).
//   out_last = 1 ở byte cuối cùng của block.
//
//   Ví dụ  "abcabcabcabcabc"  = a, b, c, Match(12,3)
//     cờ = 0b00001000 = 0x08   ->   08 61 62 63 09 03 00   (7 byte)
//
// CÁCH LÀM
//   Byte cờ phải đi TRƯỚC dữ liệu nhưng chỉ biết sau khi đã thấy 8 token,
//   nên packer gom đủ 1 nhóm vào bộ đệm (tối đa 8 x 3 = 24 byte) rồi mới
//   phát: byte cờ, rồi các byte dữ liệu.
//============================================================================
module lz77_packer #(
    parameter ADDR_W = 12                    // độ rộng distance (<= 16)
)(
    input  wire              clk,
    input  wire              rst_n,

    // ---- luồng token vào (từ lz77_encoder) ----
    input  wire              tok_valid,
    output wire              tok_ready,
    input  wire              tok_is_match,
    input  wire [7:0]        tok_literal,
    input  wire [8:0]        tok_length,
    input  wire [ADDR_W-1:0] tok_distance,
    input  wire              tok_last,

    // ---- luồng byte ra ----
    output reg               out_valid,
    input  wire              out_ready,
    output reg  [7:0]        out_data,
    output reg               out_last,

    output wire              busy            // đang gom/phát một nhóm hoặc còn byte chờ nhận
);

    localparam [1:0] P_COLLECT = 2'd0,       // gom token vào bộ đệm
                     P_FLAG    = 2'd1,       // phát byte cờ
                     P_DATA    = 2'd2;       // phát các byte dữ liệu

    reg [1:0] state;
    reg [7:0] pbuf [0:23];                   // bộ đệm dữ liệu của 1 nhóm (<= 8 token x 3 byte)
    reg [4:0] nb;                            // số byte đang có trong pbuf
    reg [4:0] ridx;                          // chỉ số byte đang phát
    reg [3:0] ni;                            // số token đã gom trong nhóm (0..8)
    reg [7:0] flags;                         // các bit cờ của nhóm
    reg       last_grp;                      // nhóm này là nhóm cuối của block

    assign tok_ready = (state == P_COLLECT);
    wire   can_send  = (!out_valid) || out_ready;

    wire [8:0]  len_m3  = tok_length - 9'd3;             // 3..258 -> 0..255
    wire [31:0] dist32  = tok_distance;                  // mở rộng an toàn cho mọi ADDR_W
    wire [15:0] dist16  = dist32[15:0];

    assign busy = (state != P_COLLECT) | out_valid | (ni != 4'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= P_COLLECT;
            nb        <= 5'd0;
            ridx      <= 5'd0;
            ni        <= 4'd0;
            flags     <= 8'd0;
            last_grp  <= 1'b0;
            out_valid <= 1'b0;
            out_data  <= 8'd0;
            out_last  <= 1'b0;
        end else begin
            if (out_valid && out_ready) out_valid <= 1'b0;

            case (state)
            //----------------------------------------------------------------
            // P_COLLECT: nhận token, ghi byte của token vào pbuf, ghi bit cờ.
            // Đủ 8 token hoặc gặp token cuối của block thì chuyển sang phát.
            //----------------------------------------------------------------
            P_COLLECT: begin
                if (tok_valid) begin
                    flags <= ((ni == 4'd0) ? 8'd0 : flags) | ({7'd0, tok_is_match} << ni);
                    if (tok_is_match) begin
                        pbuf[nb]            <= len_m3[7:0];
                        pbuf[nb + 5'd1]     <= dist16[7:0];
                        pbuf[nb + 5'd2]     <= dist16[15:8];
                        nb                  <= nb + 5'd3;
                    end else begin
                        pbuf[nb]            <= tok_literal;
                        nb                  <= nb + 5'd1;
                    end
                    ni <= ni + 4'd1;
                    if ((ni == 4'd7) || tok_last) begin
                        last_grp <= tok_last;
                        state    <= P_FLAG;
                    end
                end
            end
            //----------------------------------------------------------------
            // P_FLAG: phát byte cờ (không bao giờ là byte cuối vì nhóm có >= 1 token)
            //----------------------------------------------------------------
            P_FLAG: begin
                if (can_send) begin
                    out_valid <= 1'b1;
                    out_data  <= flags;
                    out_last  <= 1'b0;
                    ridx      <= 5'd0;
                    state     <= P_DATA;
                end
            end
            //----------------------------------------------------------------
            // P_DATA: phát lần lượt các byte trong pbuf. Byte cuối của nhóm
            // cuối cùng mang out_last. Hết thì dọn bộ đệm, quay về gom nhóm mới.
            //----------------------------------------------------------------
            P_DATA: begin
                if (can_send) begin
                    if (ridx < nb) begin
                        out_valid <= 1'b1;
                        out_data  <= pbuf[ridx];
                        out_last  <= last_grp && (ridx == nb - 5'd1);
                        ridx      <= ridx + 5'd1;
                    end else begin
                        nb    <= 5'd0;
                        ni    <= 4'd0;
                        state <= P_COLLECT;
                    end
                end
            end
            //----------------------------------------------------------------
            default: state <= P_COLLECT;
            endcase
        end
    end

endmodule
