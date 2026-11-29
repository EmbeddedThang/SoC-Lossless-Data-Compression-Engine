//============================================================================
// lz77_decoder.v  -  Bộ giải nén LZ77 (đối ngẫu của lz77_encoder.v)
//
// NHIỆM VỤ
//   Nhận luồng token do lz77_encoder phát ra và dựng lại dữ liệu gốc.
//     - LITERAL        : ghi nguyên 1 byte ra
//     - MATCH(len,dist): copy `len` byte, mỗi byte lấy từ `dist` vị trí phía sau,
//                        COPY TỪNG BYTE MỘT (byte vừa ghi lại thành nguồn cho
//                        byte kế tiếp, nên distance < length vẫn đúng - overlap)
//
// GIAO DIỆN
//   Vào : tok_valid/tok_ready + tok_is_match, tok_literal, tok_length,
//         tok_distance, tok_last  (cùng định nghĩa với lz77_encoder)
//   Ra  : out_valid/out_ready + out_data[7:0], out_last
//         out_last = 1 ở byte cuối cùng của block.
//   err : cờ lỗi, = 1 nếu block có token sai chuẩn (distance = 0, distance lớn
//         hơn số byte đã giải nén, length < 3 hoặc > MAX_LEN). Giữ nguyên đến
//         khi token đầu tiên của block kế tiếp được nhận. Có lỗi thì dữ liệu
//         ra không đáng tin, nhưng decoder KHÔNG bị treo.
//
// BỘ NHỚ
//   1 RAM lịch sử 2^ADDR_W byte (ghi 1 cổng, đọc 1 cổng, đọc đồng bộ).
//   Mỗi block bắt đầu lại từ vị trí 0 (không giữ lịch sử qua block, giống encoder).
//
// TỐC ĐỘ (bản baseline, đơn giản)
//   Literal : 2 chu kỳ/byte.   Byte của match : 4 chu kỳ/byte.
//   (đã tính khi bên nhận luôn sẵn sàng out_ready = 1)
//============================================================================
module lz77_decoder #(
    parameter ADDR_W  = 12,         // kích thước block tối đa = 2^ADDR_W byte
    parameter MAX_LEN = 258         // độ dài match tối đa hợp lệ
)(
    input  wire              clk,
    input  wire              rst_n,

    // ---- luồng token vào ----
    input  wire              tok_valid,
    output wire              tok_ready,      // sẵn sàng nhận token (khi IDLE)
    input  wire              tok_is_match,
    input  wire [7:0]        tok_literal,
    input  wire [8:0]        tok_length,
    input  wire [ADDR_W-1:0] tok_distance,
    input  wire              tok_last,

    // ---- luồng byte ra ----
    output reg               out_valid,
    input  wire              out_ready,
    output reg  [7:0]        out_data,
    output reg               out_last,       // byte cuối của block

    // ---- trạng thái ----
    output wire              busy,           // 1 khi đang trong giữa một block
    output reg               err,            // block có token sai chuẩn
    output reg  [31:0]       cycle_cnt       // chu kỳ từ token đầu đến byte cuối của block
);

    localparam DEPTH = (1 << ADDR_W);

    // ---- trạng thái FSM ----
    localparam [2:0] D_IDLE = 3'd0,   // chờ token
                     D_OUT  = 3'd1,   // giữ out_valid đến khi bên nhận lấy byte
                     D_RD   = 3'd2,   // đặt địa chỉ đọc byte nguồn của match
                     D_RDW  = 3'd3,   // chờ RAM
                     D_CP   = 3'd4;   // lấy byte nguồn, ghi lại + đưa ra

    reg [2:0]        state;
    reg [ADDR_W-1:0] wr_ptr;          // vị trí ghi tiếp theo (= số byte đã giải nén)
    reg [ADDR_W-1:0] src;             // vị trí byte nguồn đang copy
    reg [ADDR_W-1:0] rd_addr;         // địa chỉ đọc RAM
    reg [8:0]        remaining;       // số byte match còn phải copy
    reg              in_match;        // token đang xử lý là match
    reg              blk_last;        // token đang xử lý là token cuối của block
    reg              blk_start;       // 1 = chưa nhận token nào của block hiện tại
    reg [7:0]        r_q;             // dữ liệu đọc ra từ RAM

    //------------------------------------------------------------------------
    // RAM lịch sử: ghi 1 cổng, đọc đồng bộ 1 cổng (suy ra được M10K).
    // Địa chỉ đọc là thanh ghi: đặt ở chu kỳ C thì r_q dùng được ở chu kỳ C+2
    // (đó là lý do có D_RDW).
    //------------------------------------------------------------------------
    reg [7:0] mem [0:DEPTH-1];

    assign tok_ready = (state == D_IDLE);
    wire accept  = tok_valid & tok_ready;          // nhận 1 token ở chu kỳ này
    wire lit_acc = accept & ~tok_is_match;         // nhận 1 literal

    // Ghi RAM: literal ghi ngay lúc nhận; byte của match ghi ở D_CP.
    wire       mem_we    = lit_acc | (state == D_CP);
    wire [7:0] mem_wdata = lit_acc ? tok_literal : r_q;

    always @(posedge clk) begin
        if (mem_we) mem[wr_ptr] <= mem_wdata;
        r_q <= mem[rd_addr];
    end

    // Token sai chuẩn (chỉ để báo lỗi, không dùng để chặn xử lý)
    wire bad_tok = tok_is_match &&
                   ((tok_distance == 0) || (tok_distance > wr_ptr) ||
                    (tok_length < 3)    || (tok_length > MAX_LEN));

    assign busy = ~blk_start;

    //------------------------------------------------------------------------
    // FSM chính
    //------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= D_IDLE;
            wr_ptr    <= {ADDR_W{1'b0}};
            src       <= {ADDR_W{1'b0}};
            rd_addr   <= {ADDR_W{1'b0}};
            remaining <= 9'd0;
            in_match  <= 1'b0;
            blk_last  <= 1'b0;
            blk_start <= 1'b1;
            out_valid <= 1'b0;
            out_data  <= 8'd0;
            out_last  <= 1'b0;
            err       <= 1'b0;
            cycle_cnt <= 32'd0;
        end else begin
            // Đếm chu kỳ trong lúc đang ở giữa một block
            if (!blk_start) cycle_cnt <= cycle_cnt + 1'b1;

            case (state)
            //----------------------------------------------------------------
            // D_IDLE: nhận 1 token.
            //   literal: ghi RAM (mem_we ở trên) và đưa byte ra luôn.
            //   match  : tính vị trí nguồn = wr_ptr - distance rồi đi copy.
            //----------------------------------------------------------------
            D_IDLE: begin
                if (tok_valid) begin
                    // token đầu của block thì xoá cờ lỗi cũ trước khi ghi nhận lỗi mới
                    err <= (blk_start ? 1'b0 : err) | bad_tok;
                    if (blk_start) begin
                        blk_start <= 1'b0;
                        cycle_cnt <= 32'd0;
                    end
                    blk_last <= tok_last;
                    in_match <= tok_is_match;

                    if (!tok_is_match) begin
                        out_data  <= tok_literal;
                        out_valid <= 1'b1;
                        out_last  <= tok_last;
                        wr_ptr    <= wr_ptr + 1'b1;
                        remaining <= 9'd0;
                        state     <= D_OUT;
                    end else begin
                        // length = 0 là token sai: coi như 1 để không bị treo (err đã bật)
                        remaining <= (tok_length == 9'd0) ? 9'd1 : tok_length;
                        src       <= wr_ptr - tok_distance;     // lùi `distance` byte
                        state     <= D_RD;
                    end
                end
            end
            //----------------------------------------------------------------
            // Vòng copy 1 byte của match: D_RD -> D_RDW -> D_CP -> D_OUT
            //----------------------------------------------------------------
            D_RD: begin
                rd_addr <= src;
                state   <= D_RDW;
            end
            D_RDW: state <= D_CP;                      // chờ RAM chốt dữ liệu
            D_CP: begin
                // r_q đã có byte nguồn: ghi lại vào RAM (mem_we) và đưa ra ngoài
                out_data  <= r_q;
                out_valid <= 1'b1;
                out_last  <= blk_last && (remaining == 9'd1);
                wr_ptr    <= wr_ptr + 1'b1;
                src       <= src + 1'b1;
                remaining <= remaining - 1'b1;
                state     <= D_OUT;
            end
            //----------------------------------------------------------------
            // D_OUT: giữ out_valid = 1 đến khi bên nhận lấy byte (out_ready).
            //   Còn byte của match -> quay lại copy tiếp.
            //   Hết token -> về IDLE; nếu là byte cuối của block thì reset
            //   con trỏ ghi để chuẩn bị block mới.
            //----------------------------------------------------------------
            D_OUT: begin
                if (out_ready) begin
                    out_valid <= 1'b0;
                    if (in_match && (remaining != 9'd0)) begin
                        state <= D_RD;
                    end else begin
                        state <= D_IDLE;
                        if (out_last) begin
                            wr_ptr    <= {ADDR_W{1'b0}};
                            blk_start <= 1'b1;
                        end
                    end
                end
            end
            //----------------------------------------------------------------
            default: state <= D_IDLE;
            endcase
        end
    end

endmodule
