`timescale 1ns/1ps
//============================================================================
// huffman_decoder.v - Canonical Dynamic Huffman Decoder (Block-based)
//
// Giai ma luong byte nen tu huffman_encoder.v:
//   - Byte 0..1 : orig_len[15:0] (little-endian, so byte goc cua block)
//   - Byte 2    : num_syms - 1   (0..255, tuong ung 1..256 ky tu khac nhau)
//   - Tiep theo : num_syms cap (symbol[7:0], code_len[7:0])
//   - Tiep theo : bitstream Canonical Huffman (MSB-first, in_last o byte cuoi)
//
// Phuong phap giai ma (Moffat-Turpin Canonical Decoding):
//   - Tai tao bang first_code[L], first_idx[L], bl_count[L] va sym_lut[0..255]
//   - Giai ma tuan tu 1 bit/chu ky bang phep so sanh (cur_code - first_code[L] < bl_count[L])
//     khong can tim kiem 256 nhanh song song.
//============================================================================
module huffman_decoder #(
    parameter ADDR_W   = 12,        // ho tro block toi da 2^ADDR_W byte (4096)
    parameter MAX_BITS = 24         // do dai ma Huffman toi da (khop voi encoder)
)(
    input  wire        clk,
    input  wire        rst_n,

    // ---- luong byte nen vao ----
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [7:0]  in_data,
    input  wire        in_last,

    // ---- luong byte giai nen ra ----
    output reg         out_valid,
    input  wire        out_ready,
    output reg  [7:0]  out_data,
    output reg         out_last,

    // ---- trang thai / bao loi / do hieu nang ----
    output wire        busy,
    output reg         error,
    output reg  [31:0] cycle_cnt
);

    localparam CLEN_W = 5;
    localparam CODE_W = 24;

    // ---- ma hoa trang thai FSM ----
    localparam [3:0] S_IDLE       = 4'd0,
                     S_HDR_LEN1   = 4'd1,
                     S_HDR_NSYM   = 4'd2,
                     S_HDR_SYM    = 4'd3,
                     S_HDR_CLEN   = 4'd4,
                     S_NEXT_CODE  = 4'd5,
                     S_FILL_LUT   = 4'd6,
                     S_DECODE     = 4'd7,
                     S_NEED_BYTE  = 4'd8,
                     S_EMIT_WAIT  = 4'd9,
                     S_DRAIN_LAST = 4'd10,
                     S_ERR_CLEAR  = 4'd11;

    reg [3:0]        state;
    reg [15:0]       orig_len;
    reg [15:0]       dec_cnt;
    reg [8:0]        num_syms;
    reg [8:0]        hdr_cnt;
    reg [7:0]        cur_sym;
    reg [8:0]        idx;
    reg [4:0]        bits;

    // ---- bang Canonical Huffman ----
    reg [CLEN_W-1:0] code_len   [0:255];
    reg [7:0]        sym_lut    [0:255];
    reg [8:0]        bl_count   [0:MAX_BITS];
    reg [CODE_W-1:0] first_code [0:MAX_BITS];
    reg [8:0]        first_idx  [0:MAX_BITS];
    reg [8:0]        write_idx  [0:MAX_BITS];

    reg [CODE_W-1:0] canon_tmp;
    reg [8:0]        sym_off;

    // ---- bo dem bit dau vao va bo giai ma ----
    reg [7:0]        in_buf;
    reg [3:0]        in_bit_cnt;
    reg              saw_in_last;
    reg [CODE_W-1:0] cur_code;
    reg [CLEN_W-1:0] cur_len;

    // ---- tin hieu ready chi phu thuoc trang thai (chuan valid/ready) ----
    assign in_ready = (state == S_IDLE)      ||
                      (state == S_HDR_LEN1)  ||
                      (state == S_HDR_NSYM)  ||
                      (state == S_HDR_SYM)   ||
                      (state == S_HDR_CLEN)  ||
                      (state == S_NEED_BYTE) ||
                      (state == S_DRAIN_LAST);

    assign busy = (state != S_IDLE);

    // ---- logic to hop cho S_NEXT_CODE & S_DECODE ----
    wire [CODE_W-1:0] next_c_w   = (canon_tmp + {{(CODE_W-9){1'b0}}, bl_count[bits]}) << 1;
    wire [8:0]        next_off_w = sym_off + bl_count[bits];

    wire [CLEN_W-1:0] lut_clen   = code_len[idx[7:0]];
    wire [8:0]        lut_widx   = write_idx[lut_clen];

    wire              next_bit      = in_buf[7];
    wire [CODE_W-1:0] next_code_val = {cur_code[CODE_W-2:0], next_bit};
    wire [CLEN_W-1:0] next_len_val  = cur_len + 5'd1;

    wire [CODE_W-1:0] fc_cur  = first_code[next_len_val];
    wire [8:0]        bc_cur  = bl_count[next_len_val];
    wire [8:0]        fi_cur  = first_idx[next_len_val];
    wire [CODE_W-1:0] diff_w  = next_code_val - fc_cur;
    wire              match_hit = (bc_cur != 9'd0) &&
                                  (next_code_val >= fc_cur) &&
                                  (diff_w < {{(CODE_W-9){1'b0}}, bc_cur});
    wire [7:0]        matched_lut_idx = fi_cur[7:0] + diff_w[7:0];

    integer ri;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            orig_len    <= 16'd0;
            dec_cnt     <= 16'd0;
            num_syms    <= 9'd0;
            hdr_cnt     <= 9'd0;
            cur_sym     <= 8'd0;
            idx         <= 9'd0;
            bits        <= 5'd1;
            canon_tmp   <= {CODE_W{1'b0}};
            sym_off     <= 9'd0;
            in_buf      <= 8'd0;
            in_bit_cnt  <= 4'd0;
            saw_in_last <= 1'b0;
            cur_code    <= {CODE_W{1'b0}};
            cur_len     <= {CLEN_W{1'b0}};
            out_valid   <= 1'b0;
            out_data    <= 8'd0;
            out_last    <= 1'b0;
            error       <= 1'b0;
            cycle_cnt   <= 32'd0;
            for (ri = 0; ri < 256; ri = ri + 1) begin
                code_len[ri] <= {CLEN_W{1'b0}};
                sym_lut[ri]  <= 8'd0;
            end
            for (ri = 0; ri <= MAX_BITS; ri = ri + 1) begin
                bl_count[ri]   <= 9'd0;
                first_code[ri] <= {CODE_W{1'b0}};
                first_idx[ri]  <= 9'd0;
                write_idx[ri]  <= 9'd0;
            end
        end else begin
            if (state != S_IDLE) cycle_cnt <= cycle_cnt + 1'b1;

            case (state)
            //----------------------------------------------------------
            // Byte 0: orig_len[7:0]
            //----------------------------------------------------------
            S_IDLE: begin
                if (in_valid) begin
                    orig_len[7:0] <= in_data;
                    dec_cnt       <= 16'd0;
                    in_bit_cnt    <= 4'd0;
                    saw_in_last   <= 1'b0;
                    cur_code      <= {CODE_W{1'b0}};
                    cur_len       <= {CLEN_W{1'b0}};
                    error         <= 1'b0;
                    cycle_cnt     <= 32'd0;
                    for (ri = 0; ri <= MAX_BITS; ri = ri + 1) begin
                        bl_count[ri] <= 9'd0;
                    end
                    if (in_last) begin
                        error <= 1'b1;
                        state <= S_IDLE;
                    end else begin
                        state <= S_HDR_LEN1;
                    end
                end
            end

            //----------------------------------------------------------
            // Byte 1: orig_len[15:8]
            //----------------------------------------------------------
            S_HDR_LEN1: begin
                if (in_valid) begin
                    orig_len[15:8] <= in_data;
                    if (in_last) begin
                        error <= 1'b1;
                        state <= S_IDLE;
                    end else begin
                        state <= S_HDR_NSYM;
                    end
                end
            end

            //----------------------------------------------------------
            // Byte 2: num_syms - 1
            //----------------------------------------------------------
            S_HDR_NSYM: begin
                if (in_valid) begin
                    num_syms <= {1'b0, in_data} + 9'd1;
                    hdr_cnt  <= 9'd0;
                    if (in_last || (orig_len == 16'd0)) begin
                        error <= 1'b1;
                        state <= in_last ? S_IDLE : S_DRAIN_LAST;
                    end else begin
                        state <= S_HDR_SYM;
                    end
                end
            end

            //----------------------------------------------------------
            // Doc danh sach num_syms cap (symbol, code_len)
            //----------------------------------------------------------
            S_HDR_SYM: begin
                if (in_valid) begin
                    cur_sym <= in_data;
                    if (in_last) begin
                        error <= 1'b1;
                        idx   <= 9'd0;
                        state <= S_ERR_CLEAR;
                    end else begin
                        state <= S_HDR_CLEN;
                    end
                end
            end

            S_HDR_CLEN: begin
                if (in_valid) begin
                    if (in_last || (in_data == 8'd0) || (in_data > MAX_BITS[7:0])) begin
                        error <= 1'b1;
                        idx   <= 9'd0;
                        state <= in_last ? S_ERR_CLEAR : S_DRAIN_LAST;
                        if (in_last) saw_in_last <= 1'b1;
                    end else begin
                        code_len[cur_sym]       <= in_data[CLEN_W-1:0];
                        bl_count[in_data[4:0]]  <= bl_count[in_data[4:0]] + 1'b1;
                        if ((hdr_cnt + 9'd1) == num_syms) begin
                            bits      <= 5'd1;
                            canon_tmp <= {CODE_W{1'b0}};
                            sym_off   <= 9'd0;
                            state     <= S_NEXT_CODE;
                        end else begin
                            hdr_cnt <= hdr_cnt + 1'b1;
                            state   <= S_HDR_SYM;
                        end
                    end
                end
            end

            //----------------------------------------------------------
            // Tinh first_code[L], first_idx[L], write_idx[L] (24 chu ky)
            //----------------------------------------------------------
            S_NEXT_CODE: begin
                first_code[bits] <= canon_tmp;
                first_idx[bits]  <= sym_off;
                write_idx[bits]  <= sym_off;
                canon_tmp        <= next_c_w;
                sym_off          <= next_off_w;
                if (bits == MAX_BITS[4:0]) begin
                    idx   <= 9'd0;
                    state <= S_FILL_LUT;
                end else begin
                    bits <= bits + 1'b1;
                end
            end

            //----------------------------------------------------------
            // Xay dung bang sym_lut[0..255] va don code_len cho block sau
            //----------------------------------------------------------
            S_FILL_LUT: begin
                if (lut_clen != {CLEN_W{1'b0}}) begin
                    sym_lut[lut_widx[7:0]] <= idx[7:0];
                    write_idx[lut_clen]    <= lut_widx + 1'b1;
                    code_len[idx[7:0]]     <= {CLEN_W{1'b0}};
                end
                if (idx == 9'd255) state <= S_DECODE;
                else               idx   <= idx + 1'b1;
            end

            //----------------------------------------------------------
            // Giai ma tung bit MSB-first (1 bit/chu ky)
            //----------------------------------------------------------
            S_DECODE: begin
                if (in_bit_cnt == 4'd0) begin
                    if (saw_in_last) begin
                        error <= 1'b1;
                        state <= S_IDLE;
                    end else begin
                        state <= S_NEED_BYTE;
                    end
                end else begin
                    in_buf     <= {in_buf[6:0], 1'b0};
                    in_bit_cnt <= in_bit_cnt - 1'b1;
                    if (match_hit) begin
                        out_valid <= 1'b1;
                        out_data  <= sym_lut[matched_lut_idx];
                        out_last  <= ((dec_cnt + 16'd1) == orig_len);
                        dec_cnt   <= dec_cnt + 16'd1;
                        cur_code  <= {CODE_W{1'b0}};
                        cur_len   <= {CLEN_W{1'b0}};
                        state     <= S_EMIT_WAIT;
                    end else if (next_len_val == MAX_BITS[4:0]) begin
                        error <= 1'b1;
                        state <= saw_in_last ? S_IDLE : S_DRAIN_LAST;
                    end else begin
                        cur_code <= next_code_val;
                        cur_len  <= next_len_val;
                    end
                end
            end

            //----------------------------------------------------------
            // Lay them 1 byte payload vao in_buf
            //----------------------------------------------------------
            S_NEED_BYTE: begin
                if (in_valid) begin
                    in_buf      <= in_data;
                    in_bit_cnt  <= 4'd8;
                    if (in_last) saw_in_last <= 1'b1;
                    state       <= S_DECODE;
                end
            end

            //----------------------------------------------------------
            // Cho downstream nhan byte giai nen ra (xu ly backpressure)
            //----------------------------------------------------------
            S_EMIT_WAIT: begin
                if (out_valid && out_ready) begin
                    out_valid <= 1'b0;
                    out_last  <= 1'b0;
                    if (dec_cnt == orig_len) begin
                        if (saw_in_last) state <= S_IDLE;
                        else             state <= S_DRAIN_LAST;
                    end else begin
                        state <= S_DECODE;
                    end
                end
            end

            //----------------------------------------------------------
            // Xa not luong vao neu gap loi giua block hoac con byte du
            //----------------------------------------------------------
            S_DRAIN_LAST: begin
                if (in_valid && in_last) begin
                    saw_in_last <= 1'b1;
                    if (error) begin
                        idx   <= 9'd0;
                        state <= S_ERR_CLEAR;
                    end else begin
                        state <= S_IDLE;
                    end
                end
            end

            S_ERR_CLEAR: begin
                code_len[idx[7:0]] <= {CLEN_W{1'b0}};
                if (idx == 9'd255) state <= S_IDLE;
                else               idx   <= idx + 1'b1;
            end

            default: state <= S_IDLE;
            endcase
        end
    end

endmodule
