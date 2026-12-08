`timescale 1ns/1ps
//============================================================================
// lossless_codec_avalon.v
// Wrapper gop 3 encoder + 3 decoder thanh 1 Avalon-MM Slave 32-bit cho
// Platform Designer (khong dung DMA, ten cong theo chuan iClk/iReset_n/...).
//============================================================================
module lossless_codec_avalon #(
    parameter ADDR_W     = 12,
    parameter MAX_BITS   = 24,
    parameter MAX_LEN    = 258,
    parameter MAX_DIST   = 4095,
    parameter FIFO_DEPTH = 4096
)(
    input  wire        iClk,
    input  wire        iReset_n,

    // Avalon Memory-Mapped Slave (32-bit, active-low chipselect/write/read)
    input  wire        iChipSelect_n,
    input  wire        iWrite_n,
    input  wire        iRead_n,
    input  wire [2:0]  iAddress,
    input  wire [31:0] iData,
    output reg  [31:0] oData,

    // Interrupt Sender (tuy chon noi vao Nios II irq)
    output wire        oIrq
);

    localparam PTR_W = $clog2(FIFO_DEPTH);

    localparam A_CTRL   = 3'd0,
               A_CFG    = 3'd1,
               A_STATUS = 3'd2,
               A_DIN    = 3'd3,
               A_DOUT   = 3'd4,
               A_INLEN  = 3'd5,
               A_OUTCNT = 3'd6,
               A_CYC    = 3'd7;

    localparam M_RLE = 2'd0,
               M_HUF = 2'd1,
               M_LZ  = 2'd2;

    wire bus_sel   = ~iChipSelect_n;
    wire bus_write = bus_sel & (~iWrite_n);
    wire bus_read  = bus_sel & (~iRead_n);

    // ------------------------------------------------------------------------
    // Thanh ghi cau hinh & dieu khien
    // ------------------------------------------------------------------------
    reg  [1:0]  mode_cfg, mode_act;
    reg         dir_cfg,  dir_act;
    reg         irq_en;
    reg         armed, done_f, cfg_err, dec_err_lat;
    reg  [31:0] in_len_cfg, in_len_act;
    reg  [31:0] in_fed_cnt, out_cnt;
    reg         eng_last_seen;

    wire start_cmd = bus_write && (iAddress == A_CTRL) && iData[0] && !armed;
    wire clr_cmd   = bus_write && (iAddress == A_CTRL) && iData[1];

    wire cfg_bad = (mode_cfg == 2'd3) ||
                   (in_len_cfg == 32'd0) ||
                   ((mode_cfg != M_RLE) && (in_len_cfg > 32'd4096));

    reg  soft_rst_r;
    wire core_rst_n = iReset_n & (~soft_rst_r);

    // ------------------------------------------------------------------------
    // TX FIFO
    // ------------------------------------------------------------------------
    reg  [7:0]       tx_mem [0:FIFO_DEPTH-1];
    reg  [PTR_W-1:0] tx_wr_ptr, tx_rd_ptr;
    reg  [PTR_W:0]   tx_cnt;

    wire tx_full  = (tx_cnt == FIFO_DEPTH[PTR_W:0]);
    wire tx_empty = (tx_cnt == {(PTR_W+1){1'b0}});

    wire tx_push = bus_write && (iAddress == A_DIN) && !tx_full;

    wire       eng_in_valid;
    wire       eng_in_ready;
    wire [7:0] eng_in_data = tx_mem[tx_rd_ptr];
    wire       eng_in_last = (in_fed_cnt + 32'd1 == in_len_act);

    wire tx_pop = armed && !eng_last_seen && !tx_empty && eng_in_ready;
    assign eng_in_valid = armed && !eng_last_seen && !tx_empty;

    // ------------------------------------------------------------------------
    // RX FIFO
    // ------------------------------------------------------------------------
    reg  [8:0]       rx_mem [0:FIFO_DEPTH-1];
    reg  [PTR_W-1:0] rx_wr_ptr, rx_rd_ptr;
    reg  [PTR_W:0]   rx_cnt;

    wire rx_full  = (rx_cnt == FIFO_DEPTH[PTR_W:0]);
    wire rx_empty = (rx_cnt == {(PTR_W+1){1'b0}});

    wire rx_pop = bus_read && (iAddress == A_DOUT) && !rx_empty;

    // ------------------------------------------------------------------------
    // Nhanh ENCODE: RLE / HUFFMAN / LZ77
    // ------------------------------------------------------------------------
    wire enc_active  = armed && (!dir_act);
    wire enc_sel_rle = enc_active && (mode_act == M_RLE);
    wire enc_sel_huf = enc_active && (mode_act == M_HUF);
    wire enc_sel_lz  = enc_active && (mode_act == M_LZ);

    wire        rle_e_in_ready, rle_e_out_valid, rle_e_out_last, rle_e_busy;
    wire [7:0]  rle_e_out_data;
    wire [31:0] rle_e_cyc;

    rle_encoder u_rle_enc (
        .clk       (iClk),
        .rst_n     (core_rst_n),
        .in_valid  (eng_in_valid && enc_sel_rle),
        .in_ready  (rle_e_in_ready),
        .in_data   (eng_in_data),
        .in_last   (eng_in_last),
        .out_valid (rle_e_out_valid),
        .out_ready (enc_sel_rle && !rx_full),
        .out_data  (rle_e_out_data),
        .out_last  (rle_e_out_last),
        .busy      (rle_e_busy),
        .cycle_cnt (rle_e_cyc)
    );

    wire        huf_e_in_ready, huf_e_out_valid, huf_e_out_last, huf_e_busy;
    wire [7:0]  huf_e_out_data;
    wire [31:0] huf_e_cyc;

    huffman_encoder #(.ADDR_W(ADDR_W), .MAX_BITS(MAX_BITS)) u_huf_enc (
        .clk       (iClk),
        .rst_n     (core_rst_n),
        .in_valid  (eng_in_valid && enc_sel_huf),
        .in_ready  (huf_e_in_ready),
        .in_data   (eng_in_data),
        .in_last   (eng_in_last),
        .out_valid (huf_e_out_valid),
        .out_ready (enc_sel_huf && !rx_full),
        .out_data  (huf_e_out_data),
        .out_last  (huf_e_out_last),
        .busy      (huf_e_busy),
        .cycle_cnt (huf_e_cyc)
    );

    wire              lz_e_in_ready, lz_e_tok_valid, lz_e_tok_ready;
    wire              lz_e_tok_is_match, lz_e_tok_last, lz_e_busy;
    wire [7:0]        lz_e_tok_literal;
    wire [8:0]        lz_e_tok_length;
    wire [ADDR_W-1:0] lz_e_tok_distance;
    wire [31:0]       lz_e_cyc;

    lz77_encoder #(
        .ADDR_W   (ADDR_W),
        .HASH_W   (ADDR_W),
        .MAX_LEN  (MAX_LEN),
        .MAX_DIST (MAX_DIST)
    ) u_lz_enc (
        .clk          (iClk),
        .rst_n        (core_rst_n),
        .in_valid     (eng_in_valid && enc_sel_lz),
        .in_ready     (lz_e_in_ready),
        .in_data      (eng_in_data),
        .in_last      (eng_in_last),
        .tok_valid    (lz_e_tok_valid),
        .tok_ready    (lz_e_tok_ready),
        .tok_is_match (lz_e_tok_is_match),
        .tok_literal  (lz_e_tok_literal),
        .tok_length   (lz_e_tok_length),
        .tok_distance (lz_e_tok_distance),
        .tok_last     (lz_e_tok_last),
        .busy         (lz_e_busy),
        .cycle_cnt    (lz_e_cyc)
    );

    reg        pk_busy, pk_last;
    reg [31:0] pk_word;
    reg [1:0]  pk_cnt;

    wire [31:0] lz_tok_word = {
        lz_e_tok_last,
        lz_e_tok_is_match,
        {(11-ADDR_W){1'b0}},
        lz_e_tok_length[8],
        lz_e_tok_distance,
        (lz_e_tok_is_match ? lz_e_tok_length[7:0] : lz_e_tok_literal)
    };

    assign lz_e_tok_ready = enc_sel_lz && !pk_busy;
    wire       lz_e_pk_valid = pk_busy;
    wire [7:0] lz_e_pk_data  = pk_word[pk_cnt*8 +: 8];
    wire       lz_e_pk_last  = pk_last && (pk_cnt == 2'd3);

    always @(posedge iClk or negedge core_rst_n) begin
        if (!core_rst_n) begin
            pk_busy <= 1'b0;
            pk_last <= 1'b0;
            pk_word <= 32'd0;
            pk_cnt  <= 2'd0;
        end else begin
            if (lz_e_tok_valid && lz_e_tok_ready) begin
                pk_word <= lz_tok_word;
                pk_last <= lz_e_tok_last;
                pk_cnt  <= 2'd0;
                pk_busy <= 1'b1;
            end else if (pk_busy && enc_sel_lz && !rx_full) begin
                if (pk_cnt == 2'd3) begin
                    pk_busy <= 1'b0;
                    pk_cnt  <= 2'd0;
                end else begin
                    pk_cnt <= pk_cnt + 2'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Nhanh DECODE: RLE / HUFFMAN / LZ77
    // ------------------------------------------------------------------------
    wire dec_active  = armed && dir_act;
    wire dec_sel_rle = dec_active && (mode_act == M_RLE);
    wire dec_sel_huf = dec_active && (mode_act == M_HUF);
    wire dec_sel_lz  = dec_active && (mode_act == M_LZ);

    wire        rle_d_in_ready, rle_d_out_valid, rle_d_out_last, rle_d_busy, rle_d_err;
    wire [7:0]  rle_d_out_data;
    wire [31:0] rle_d_cyc;

    rle_decoder u_rle_dec (
        .clk       (iClk),
        .rst_n     (core_rst_n),
        .in_valid  (eng_in_valid && dec_sel_rle),
        .in_ready  (rle_d_in_ready),
        .in_data   (eng_in_data),
        .in_last   (eng_in_last),
        .out_valid (rle_d_out_valid),
        .out_ready (dec_sel_rle && !rx_full),
        .out_data  (rle_d_out_data),
        .out_last  (rle_d_out_last),
        .busy      (rle_d_busy),
        .error     (rle_d_err),
        .cycle_cnt (rle_d_cyc)
    );

    wire        huf_d_in_ready, huf_d_out_valid, huf_d_out_last, huf_d_busy, huf_d_err;
    wire [7:0]  huf_d_out_data;
    wire [31:0] huf_d_cyc;

    huffman_decoder #(.ADDR_W(ADDR_W), .MAX_BITS(MAX_BITS)) u_huf_dec (
        .clk       (iClk),
        .rst_n     (core_rst_n),
        .in_valid  (eng_in_valid && dec_sel_huf),
        .in_ready  (huf_d_in_ready),
        .in_data   (eng_in_data),
        .in_last   (eng_in_last),
        .out_valid (huf_d_out_valid),
        .out_ready (dec_sel_huf && !rx_full),
        .out_data  (huf_d_out_data),
        .out_last  (huf_d_out_last),
        .busy      (huf_d_busy),
        .error     (huf_d_err),
        .cycle_cnt (huf_d_cyc)
    );

    reg  [31:0] upk_word;
    reg  [1:0]  upk_cnt;
    reg         upk_last_flag;
    reg         tok_hold_valid;

    wire        lz_d_tok_ready, lz_d_out_valid, lz_d_out_last, lz_d_busy, lz_d_err;
    wire [7:0]  lz_d_out_data;
    wire [31:0] lz_d_cyc;

    wire            lz_d_in_ready = dec_sel_lz && !tok_hold_valid;
    wire            lz_d_is_match = upk_word[30];
    wire [7:0]      lz_d_literal  = upk_word[7:0];
    wire [8:0]      lz_d_length   = {upk_word[20], upk_word[7:0]};
    wire [ADDR_W-1:0] lz_d_dist   = upk_word[19:8];
    wire            lz_d_tok_last = upk_word[31] | upk_last_flag;

    always @(posedge iClk or negedge core_rst_n) begin
        if (!core_rst_n) begin
            upk_word       <= 32'd0;
            upk_cnt        <= 2'd0;
            upk_last_flag  <= 1'b0;
            tok_hold_valid <= 1'b0;
        end else begin
            if (tok_hold_valid && lz_d_tok_ready) begin
                tok_hold_valid <= 1'b0;
                upk_last_flag  <= 1'b0;
            end
            if (eng_in_valid && dec_sel_lz && lz_d_in_ready) begin
                upk_word[upk_cnt*8 +: 8] <= eng_in_data;
                if (eng_in_last) upk_last_flag <= 1'b1;
                if (upk_cnt == 2'd3) begin
                    upk_cnt        <= 2'd0;
                    tok_hold_valid <= 1'b1;
                end else begin
                    upk_cnt <= upk_cnt + 2'd1;
                end
            end
        end
    end

    lz77_decoder #(.ADDR_W(ADDR_W), .MAX_LEN(MAX_LEN)) u_lz_dec (
        .clk          (iClk),
        .rst_n        (core_rst_n),
        .tok_valid    (tok_hold_valid && dec_sel_lz),
        .tok_ready    (lz_d_tok_ready),
        .tok_is_match (lz_d_is_match),
        .tok_literal  (lz_d_literal),
        .tok_length   (lz_d_length),
        .tok_distance (lz_d_dist),
        .tok_last     (lz_d_tok_last),
        .out_valid    (lz_d_out_valid),
        .out_ready    (dec_sel_lz && !rx_full),
        .out_data     (lz_d_out_data),
        .out_last     (lz_d_out_last),
        .busy         (lz_d_busy),
        .err          (lz_d_err),
        .cycle_cnt    (lz_d_cyc)
    );

    // ------------------------------------------------------------------------
    // Mux tin hieu vao/ra
    // ------------------------------------------------------------------------
    assign eng_in_ready = !dir_act ? ((mode_act == M_RLE) ? rle_e_in_ready :
                                      (mode_act == M_HUF) ? huf_e_in_ready : lz_e_in_ready)
                                   : ((mode_act == M_RLE) ? rle_d_in_ready :
                                      (mode_act == M_HUF) ? huf_d_in_ready : lz_d_in_ready);

    wire active_out_valid = !dir_act ? ((mode_act == M_RLE) ? rle_e_out_valid :
                                        (mode_act == M_HUF) ? huf_e_out_valid : lz_e_pk_valid)
                                     : ((mode_act == M_RLE) ? rle_d_out_valid :
                                        (mode_act == M_HUF) ? huf_d_out_valid : lz_d_out_valid);

    wire [7:0] active_out_data = !dir_act ? ((mode_act == M_RLE) ? rle_e_out_data :
                                             (mode_act == M_HUF) ? huf_e_out_data : lz_e_pk_data)
                                          : ((mode_act == M_RLE) ? rle_d_out_data :
                                             (mode_act == M_HUF) ? huf_d_out_data : lz_d_out_data);

    wire active_out_last = !dir_act ? ((mode_act == M_RLE) ? rle_e_out_last :
                                       (mode_act == M_HUF) ? huf_e_out_last : lz_e_pk_last)
                                    : ((mode_act == M_RLE) ? rle_d_out_last :
                                       (mode_act == M_HUF) ? huf_d_out_last : lz_d_out_last);

    wire active_eng_busy = !dir_act ? ((mode_act == M_RLE) ? (rle_e_busy || (tx_pop && eng_in_last)) :
                                       (mode_act == M_HUF) ? (huf_e_busy || (tx_pop && eng_in_last)) :
                                                             (lz_e_busy || pk_busy || (tx_pop && eng_in_last)))
                                    : ((mode_act == M_RLE) ? (rle_d_busy || (tx_pop && eng_in_last)) :
                                       (mode_act == M_HUF) ? (huf_d_busy || (tx_pop && eng_in_last)) :
                                                             (lz_d_busy || tok_hold_valid || (tx_pop && eng_in_last)));

    wire [31:0] active_cyc = !dir_act ? ((mode_act == M_RLE) ? rle_e_cyc :
                                         (mode_act == M_HUF) ? huf_e_cyc : lz_e_cyc)
                                      : ((mode_act == M_RLE) ? rle_d_cyc :
                                         (mode_act == M_HUF) ? huf_d_cyc : lz_d_cyc);

    wire dec_err_now = dec_active && ((mode_act == M_RLE && rle_d_err) ||
                                      (mode_act == M_HUF && huf_d_err) ||
                                      (mode_act == M_LZ  && lz_d_err));

    wire rx_push          = armed && active_out_valid && !rx_full;
    wire job_finished_now = rx_push && active_out_last;

    // ------------------------------------------------------------------------
    // Cap nhat trang thai & FIFO
    // ------------------------------------------------------------------------
    always @(posedge iClk or negedge iReset_n) begin
        if (!iReset_n) begin
            mode_cfg      <= 2'd0;
            mode_act      <= 2'd0;
            dir_cfg       <= 1'b0;
            dir_act       <= 1'b0;
            irq_en        <= 1'b0;
            armed         <= 1'b0;
            done_f        <= 1'b0;
            cfg_err       <= 1'b0;
            dec_err_lat   <= 1'b0;
            soft_rst_r    <= 1'b0;
            in_len_cfg    <= 32'd0;
            in_len_act    <= 32'd0;
            in_fed_cnt    <= 32'd0;
            out_cnt       <= 32'd0;
            eng_last_seen <= 1'b0;
            tx_wr_ptr     <= {PTR_W{1'b0}};
            tx_rd_ptr     <= {PTR_W{1'b0}};
            tx_cnt        <= {(PTR_W+1){1'b0}};
            rx_wr_ptr     <= {PTR_W{1'b0}};
            rx_rd_ptr     <= {PTR_W{1'b0}};
            rx_cnt        <= {(PTR_W+1){1'b0}};
        end else begin
            soft_rst_r <= 1'b0;

            if (bus_write) begin
                case (iAddress)
                    A_CTRL:  irq_en     <= iData[2];
                    A_CFG:   begin
                        mode_cfg   <= iData[1:0];
                        dir_cfg    <= iData[2];
                    end
                    A_INLEN: in_len_cfg <= iData;
                    default: ;
                endcase
            end

            if (clr_cmd) begin
                done_f        <= 1'b0;
                cfg_err       <= 1'b0;
                dec_err_lat   <= 1'b0;
                armed         <= 1'b0;
                eng_last_seen <= 1'b0;
                in_fed_cnt    <= 32'd0;
                out_cnt       <= 32'd0;
                tx_wr_ptr     <= {PTR_W{1'b0}};
                tx_rd_ptr     <= {PTR_W{1'b0}};
                tx_cnt        <= {(PTR_W+1){1'b0}};
                rx_wr_ptr     <= {PTR_W{1'b0}};
                rx_rd_ptr     <= {PTR_W{1'b0}};
                rx_cnt        <= {(PTR_W+1){1'b0}};
                soft_rst_r    <= 1'b1;
            end else if (start_cmd) begin
                mode_act      <= mode_cfg;
                dir_act       <= dir_cfg;
                in_len_act    <= in_len_cfg;
                in_fed_cnt    <= 32'd0;
                out_cnt       <= 32'd0;
                eng_last_seen <= 1'b0;
                dec_err_lat   <= 1'b0;
                rx_wr_ptr     <= {PTR_W{1'b0}};
                rx_rd_ptr     <= {PTR_W{1'b0}};
                rx_cnt        <= {(PTR_W+1){1'b0}};
                soft_rst_r    <= 1'b1;
                if (cfg_bad) begin
                    cfg_err <= 1'b1;
                    done_f  <= 1'b1;
                    armed   <= 1'b0;
                end else begin
                    cfg_err <= 1'b0;
                    done_f  <= 1'b0;
                    armed   <= 1'b1;
                end
            end else begin
                if (dec_err_now) dec_err_lat <= 1'b1;

                if (tx_pop) begin
                    in_fed_cnt <= in_fed_cnt + 32'd1;
                    if (eng_in_last) eng_last_seen <= 1'b1;
                end

                if (rx_push) begin
                    out_cnt <= out_cnt + 32'd1;
                    if (job_finished_now) begin
                        armed  <= 1'b0;
                        done_f <= 1'b1;
                    end
                end

                if (tx_push) begin
                    tx_mem[tx_wr_ptr] <= iData[7:0];
                    tx_wr_ptr         <= tx_wr_ptr + 1'b1;
                end
                if (tx_pop) begin
                    tx_rd_ptr <= tx_rd_ptr + 1'b1;
                end
                case ({tx_push, tx_pop})
                    2'b10:   tx_cnt <= tx_cnt + 1'b1;
                    2'b01:   tx_cnt <= tx_cnt - 1'b1;
                    default: tx_cnt <= tx_cnt;
                endcase

                if (rx_push) begin
                    rx_mem[rx_wr_ptr] <= {active_out_last, active_out_data};
                    rx_wr_ptr         <= rx_wr_ptr + 1'b1;
                end
                if (rx_pop) begin
                    rx_rd_ptr <= rx_rd_ptr + 1'b1;
                end
                case ({rx_push, rx_pop})
                    2'b10:   rx_cnt <= rx_cnt + 1'b1;
                    2'b01:   rx_cnt <= rx_cnt - 1'b1;
                    default: rx_cnt <= rx_cnt;
                endcase
            end
        end
    end

    wire any_busy = armed || active_eng_busy || (!rx_empty);
    assign oIrq = done_f & irq_en;

    // ------------------------------------------------------------------------
    // Doc thanh ghi Avalon (readLatency = 1)
    // ------------------------------------------------------------------------
    wire [8:0] rx_top_word = rx_empty ? 9'd0 : rx_mem[rx_rd_ptr];

    always @(posedge iClk) begin
        case (iAddress)
            A_CTRL:   oData <= {29'd0, irq_en, 2'b00};
            A_CFG:    oData <= {29'd0, dir_cfg, mode_cfg};
            A_STATUS: oData <= {26'd0, dec_err_lat, cfg_err, rx_empty, tx_full, done_f, any_busy};
            A_DIN:    oData <= {31'd0, tx_full};
            A_DOUT:   oData <= {23'd0, rx_top_word};
            A_INLEN:  oData <= in_len_cfg;
            A_OUTCNT: oData <= out_cnt;
            A_CYC:    oData <= active_cyc;
            default:  oData <= 32'd0;
        endcase
    end

endmodule