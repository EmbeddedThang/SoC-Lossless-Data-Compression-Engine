//============================================================================
// lz77_byte_decoder.v  -  Bộ giải nén LZ77 có giao diện BYTE (giống
//                         rle_decoder, huffman_decoder của nhóm)
//
//   byte nén vào -> [lz77_unpacker] -> token -> [lz77_decoder] -> byte gốc ra
//
// Giao diện: in_valid/in_ready/in_data/in_last  ->  out_valid/out_ready/out_data/out_last
//   - in_last đánh dấu byte cuối của dữ liệu nén của block
//   - out_last đánh dấu byte cuối của dữ liệu giải nén của block
//   - error = 1 nếu luồng nén của block hỏng hoặc có token sai chuẩn;
//     dữ liệu ra của block đó không đáng tin, nhưng đường ống KHÔNG bị treo
//     (block vẫn được đóng bằng out_last). error giữ đến block kế tiếp.
// cycle_cnt: số chu kỳ từ byte vào đầu tiên đến byte ra cuối cùng của block
//            (chính xác khi nạp từng block một).
//============================================================================
module lz77_byte_decoder #(
    parameter ADDR_W  = 12,
    parameter MAX_LEN = 258
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire        in_valid,
    output wire        in_ready,
    input  wire [7:0]  in_data,
    input  wire        in_last,

    output wire        out_valid,
    input  wire        out_ready,
    output wire [7:0]  out_data,
    output wire        out_last,

    output wire        busy,
    output wire        error,
    output reg  [31:0] cycle_cnt
);

    wire              t_valid, t_ready, t_is_match, t_last;
    wire [7:0]        t_lit;
    wire [8:0]        t_len;
    wire [ADDR_W-1:0] t_dist;
    wire              unp_busy, unp_err, dec_busy, dec_err;
    wire [31:0]       dec_cycles;                 // không dùng (đo riêng bên dưới)

    lz77_unpacker #(.ADDR_W(ADDR_W)) u_unp (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_data(in_data), .in_last(in_last),
        .tok_valid(t_valid), .tok_ready(t_ready),
        .tok_is_match(t_is_match), .tok_literal(t_lit),
        .tok_length(t_len), .tok_distance(t_dist), .tok_last(t_last),
        .busy(unp_busy), .err(unp_err)
    );

    lz77_decoder #(.ADDR_W(ADDR_W), .MAX_LEN(MAX_LEN)) u_dec (
        .clk(clk), .rst_n(rst_n),
        .tok_valid(t_valid), .tok_ready(t_ready),
        .tok_is_match(t_is_match), .tok_literal(t_lit),
        .tok_length(t_len), .tok_distance(t_dist), .tok_last(t_last),
        .out_valid(out_valid), .out_ready(out_ready), .out_data(out_data), .out_last(out_last),
        .busy(dec_busy), .err(dec_err), .cycle_cnt(dec_cycles)
    );

    assign error = unp_err | dec_err;

    // ---- đếm chu kỳ cả block ----
    reg  active;
    wire acc_in = in_valid & in_ready;
    wire done   = out_valid & out_ready & out_last;
    assign busy = active;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active    <= 1'b0;
            cycle_cnt <= 32'd0;
        end else if (!active) begin
            if (acc_in) begin
                active    <= 1'b1;
                cycle_cnt <= 32'd0;
            end
        end else begin
            cycle_cnt <= cycle_cnt + 1'b1;
            if (done) active <= 1'b0;
        end
    end

endmodule
