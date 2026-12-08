//============================================================================
// lz77_unpacker.v  -  Mở gói luồng BYTE thành luồng token LZ77
//                     (ngược lại với lz77_packer.v, cùng định dạng byte)
//
// ĐỊNH DẠNG: xem lz77_packer.v
//   nhóm = [byte cờ] + tối đa 8 token; literal 1 byte; match 3 byte
//   (length-3, distance thấp, distance cao). in_last đánh dấu byte cuối block.
//
// XỬ LÝ LỖI (luồng byte hỏng)
//   Các trường hợp sau coi là luồng hỏng:
//     - in_last rơi vào byte cờ (nhóm rỗng)
//     - in_last rơi giữa chừng một match (thiếu byte)
//     - distance lớn hơn 2^ADDR_W - 1
//   Khi đó unpacker bật cờ err và phát MỘT token "độc" Match(3, distance 0,
//   tok_last = 1). Token này cố ý sai chuẩn để lz77_decoder bật cờ err và
//   ĐÓNG block (có out_last), nhờ vậy cả đường ống không bị treo.
//   err giữ đến khi nhận byte cờ đầu tiên của block kế tiếp.
//============================================================================
module lz77_unpacker #(
    parameter ADDR_W = 12
)(
    input  wire              clk,
    input  wire              rst_n,

    // ---- luồng byte vào ----
    input  wire              in_valid,
    output wire              in_ready,
    input  wire [7:0]        in_data,
    input  wire              in_last,

    // ---- luồng token ra (vào lz77_decoder) ----
    output reg               tok_valid,
    input  wire              tok_ready,
    output reg               tok_is_match,
    output reg  [7:0]        tok_literal,
    output reg  [8:0]        tok_length,
    output reg  [ADDR_W-1:0] tok_distance,
    output reg               tok_last,

    output wire              busy,           // đang ở giữa một block
    output reg               err             // luồng byte của block hỏng
);

    localparam [2:0] U_FLAG = 3'd0,          // chờ byte cờ
                     U_B0   = 3'd1,          // byte đầu của token (literal hoặc length-3)
                     U_B1   = 3'd2,          // distance thấp
                     U_B2   = 3'd3,          // distance cao
                     U_EMIT = 3'd4;          // giữ token đến khi tok_ready

    reg [2:0] state;
    reg [7:0] flags;                         // byte cờ của nhóm hiện tại
    reg [7:0] b0, b1;                        // byte đã nhận của match
    reg [3:0] item;                          // đang xử lý token thứ mấy trong nhóm (0..7)
    reg       blk_start;                     // 1 = chưa nhận byte nào của block hiện tại

    assign in_ready = (state == U_FLAG) || (state == U_B0) ||
                      (state == U_B1)   || (state == U_B2);
    assign busy     = ~blk_start;

    wire        cur_is_match = flags[item[2:0]];
    wire [8:0]  mlen         = {1'b0, b0} + 9'd3;
    wire [15:0] dist16       = {in_data, b1};             // byte thứ 3 là phần cao
    wire [31:0] dist_hi      = {16'd0, dist16} >> ADDR_W;
    wire        dist_ok      = (dist_hi == 32'd0);

    // Phát token "độc" để decoder đóng block và báo lỗi
    task do_poison;
        begin
            tok_valid    <= 1'b1;
            tok_is_match <= 1'b1;
            tok_literal  <= 8'd0;
            tok_length   <= 9'd3;
            tok_distance <= {ADDR_W{1'b0}};
            tok_last     <= 1'b1;
            err          <= 1'b1;
            state        <= U_EMIT;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= U_FLAG;
            flags        <= 8'd0;
            b0           <= 8'd0;
            b1           <= 8'd0;
            item         <= 4'd0;
            blk_start    <= 1'b1;
            tok_valid    <= 1'b0;
            tok_is_match <= 1'b0;
            tok_literal  <= 8'd0;
            tok_length   <= 9'd0;
            tok_distance <= {ADDR_W{1'b0}};
            tok_last     <= 1'b0;
            err          <= 1'b0;
        end else begin
            case (state)
            //----------------------------------------------------------------
            // U_FLAG: nhận byte cờ. Byte đầu của block thì xoá cờ lỗi cũ.
            //----------------------------------------------------------------
            U_FLAG: begin
                if (in_valid) begin
                    if (blk_start) begin
                        blk_start <= 1'b0;
                        err       <= 1'b0;
                    end
                    flags <= in_data;
                    item  <= 4'd0;
                    if (in_last) do_poison;          // nhóm rỗng: luồng hỏng
                    else         state <= U_B0;
                end
            end
            //----------------------------------------------------------------
            // U_B0: byte đầu của token.
            //   cờ = 0 (literal): đây là cả token, phát luôn.
            //   cờ = 1 (match)  : đây là length-3, còn phải nhận 2 byte nữa.
            //----------------------------------------------------------------
            U_B0: begin
                if (in_valid) begin
                    b0 <= in_data;
                    if (!cur_is_match) begin
                        tok_valid    <= 1'b1;
                        tok_is_match <= 1'b0;
                        tok_literal  <= in_data;
                        tok_length   <= 9'd0;
                        tok_distance <= {ADDR_W{1'b0}};
                        tok_last     <= in_last;
                        state        <= U_EMIT;
                    end else if (in_last) begin
                        do_poison;                    // match bị cụt
                    end else begin
                        state <= U_B1;
                    end
                end
            end
            U_B1: begin
                if (in_valid) begin
                    b1 <= in_data;
                    if (in_last) do_poison;           // match bị cụt
                    else         state <= U_B2;
                end
            end
            U_B2: begin
                if (in_valid) begin
                    if (!dist_ok) begin
                        do_poison;                    // distance ngoài phạm vi
                    end else begin
                        tok_valid    <= 1'b1;
                        tok_is_match <= 1'b1;
                        tok_literal  <= 8'd0;
                        tok_length   <= mlen;
                        tok_distance <= dist16[ADDR_W-1:0];
                        tok_last     <= in_last;
                        state        <= U_EMIT;
                    end
                end
            end
            //----------------------------------------------------------------
            // U_EMIT: giữ token đến khi decoder nhận. Token cuối thì hết block;
            // đủ 8 token thì sang nhóm mới; còn lại thì xử lý token kế tiếp.
            //----------------------------------------------------------------
            U_EMIT: begin
                if (tok_ready) begin
                    tok_valid <= 1'b0;
                    if (tok_last) begin
                        state     <= U_FLAG;
                        blk_start <= 1'b1;
                    end else if (item == 4'd7) begin
                        state <= U_FLAG;
                    end else begin
                        item  <= item + 4'd1;
                        state <= U_B0;
                    end
                end
            end
            //----------------------------------------------------------------
            default: state <= U_FLAG;
            endcase
        end
    end

endmodule
