//============================================================================
// lz77_byte_encoder.v  -  Bộ nén LZ77 có giao diện BYTE (giống rle_encoder,
//                         huffman_encoder của nhóm)
//
//   byte vào -> [lz77_encoder] -> token -> [lz77_packer] -> byte nén ra
//
// Giao diện: in_valid/in_ready/in_data/in_last  ->  out_valid/out_ready/out_data/out_last
//   - in_last đánh dấu byte cuối của block (block <= 2^ADDR_W byte)
//   - out_last đánh dấu byte cuối của dữ liệu nén của block
//   - Mỗi lúc chỉ xử lý MỘT block: chỉ nhận byte của block mới khi block
//     trước đã được lấy hết ra ngoài (in_ready = 0 trong lúc nén và xả).
// Định dạng byte nén: xem lz77_packer.v
// cycle_cnt: số chu kỳ từ byte vào đầu tiên đến byte ra cuối cùng của block.
//============================================================================
module lz77_byte_encoder #(
    parameter ADDR_W   = 12,
    parameter HASH_W   = 12,
    parameter MAX_LEN  = 258,
    parameter MAX_DIST = 4095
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
    output reg  [31:0] cycle_cnt
);

    // ---- dây nối giữa encoder và packer ----
    wire              t_valid, t_ready, t_is_match, t_last;
    wire [7:0]        t_lit;
    wire [8:0]        t_len;
    wire [ADDR_W-1:0] t_dist;
    wire              enc_in_ready, enc_busy, pk_busy;
    wire [31:0]       enc_cycles;                 // không dùng (đo riêng bên dưới)

    // Chỉ nhận block mới khi packer đã xả xong block trước
    wire gate     = ~pk_busy;
    assign in_ready = enc_in_ready & gate;
    wire acc_in   = in_valid & in_ready;

    lz77_encoder #(.ADDR_W(ADDR_W), .HASH_W(HASH_W), .MAX_LEN(MAX_LEN), .MAX_DIST(MAX_DIST)) u_enc (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid & gate), .in_ready(enc_in_ready), .in_data(in_data), .in_last(in_last),
        .tok_valid(t_valid), .tok_ready(t_ready),
        .tok_is_match(t_is_match), .tok_literal(t_lit),
        .tok_length(t_len), .tok_distance(t_dist), .tok_last(t_last),
        .busy(enc_busy), .cycle_cnt(enc_cycles)
    );

    lz77_packer #(.ADDR_W(ADDR_W)) u_pk (
        .clk(clk), .rst_n(rst_n),
        .tok_valid(t_valid), .tok_ready(t_ready),
        .tok_is_match(t_is_match), .tok_literal(t_lit),
        .tok_length(t_len), .tok_distance(t_dist), .tok_last(t_last),
        .out_valid(out_valid), .out_ready(out_ready), .out_data(out_data), .out_last(out_last),
        .busy(pk_busy)
    );

    // ---- đếm chu kỳ cả block: từ byte vào đầu tiên đến byte ra cuối cùng ----
    reg  active;
    wire done = out_valid & out_ready & out_last;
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
