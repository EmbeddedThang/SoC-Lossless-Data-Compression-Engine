`timescale 1ns/1ps
//============================================================================
// tb_lz77_decoder.v  -  Testbench tự kiểm tra cho lz77_decoder
//
// PHẦN A (directed): tự đưa token viết tay vào decoder, kiểm tra byte ra.
//   - ví dụ abracadabra, overlap (aaaaaaaa, abababab), match dài tối đa 258,
//   - token sai chuẩn (distance quá xa) -> cờ err phải bật, decoder không treo,
//   - khối hợp lệ ngay sau lỗi phải chạy đúng và xoá cờ err.
// PHẦN B (round trip): dữ liệu -> lz77_encoder -> lz77_decoder -> so với dữ liệu gốc.
//   Có chèn khoảng trống ở đầu vào và backpressure ngẫu nhiên ở đầu ra.
//
// Cả hai phần đều kiểm tra: đủ số byte, từng byte đúng, out_last đúng 1 lần,
// cờ err đúng như mong đợi, decoder không còn busy sau khi xong block.
//
// CHẠY (Icarus Verilog):
//   iverilog -g2005 -o simd lz77_encoder.v lz77_decoder.v tb_lz77_decoder.v && vvp simd
// ModelSim: vlog lz77_encoder.v lz77_decoder.v tb_lz77_decoder.v
//           vsim -c work.tb_lz77_decoder -do "run -all; quit"
//============================================================================
module tb_lz77_decoder;

    parameter ADDR_W   = 12;
    parameter DEPTH    = (1 << ADDR_W);
    parameter MAX_LEN  = 258;
    parameter MAX_DIST = DEPTH - 1;

    // ---------------- clock / reset ----------------
    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;                        // 50 MHz

    // ---------------- encoder (phần B) ----------------
    reg                in_valid = 1'b0;
    wire               in_ready;
    reg  [7:0]         in_data  = 8'd0;
    reg                in_last  = 1'b0;

    wire               enc_tok_valid;
    wire               enc_tok_is_match;
    wire [7:0]         enc_tok_literal;
    wire [8:0]         enc_tok_length;
    wire [ADDR_W-1:0]  enc_tok_distance;
    wire               enc_tok_last;
    wire               enc_busy;
    wire [31:0]        enc_cycles;
    wire               dec_tok_ready;

    lz77_encoder #(.ADDR_W(ADDR_W), .HASH_W(12), .MAX_LEN(MAX_LEN), .MAX_DIST(MAX_DIST)) enc (
        .clk(clk), .rst_n(rst_n),
        .in_valid(in_valid), .in_ready(in_ready), .in_data(in_data), .in_last(in_last),
        .tok_valid(enc_tok_valid), .tok_ready(dec_tok_ready),
        .tok_is_match(enc_tok_is_match), .tok_literal(enc_tok_literal),
        .tok_length(enc_tok_length), .tok_distance(enc_tok_distance), .tok_last(enc_tok_last),
        .busy(enc_busy), .cycle_cnt(enc_cycles)
    );

    // ---------------- nguồn token cho decoder: encoder hoặc tự đưa (phần A) ----------------
    reg                sel_direct = 1'b0;
    reg                d_valid    = 1'b0;
    reg                d_is_match = 1'b0;
    reg  [7:0]         d_lit      = 8'd0;
    reg  [8:0]         d_len      = 9'd0;
    reg  [ADDR_W-1:0]  d_dist     = {ADDR_W{1'b0}};
    reg                d_last     = 1'b0;

    wire               dec_tok_valid    = sel_direct ? d_valid    : enc_tok_valid;
    wire               dec_tok_is_match = sel_direct ? d_is_match : enc_tok_is_match;
    wire [7:0]         dec_tok_literal  = sel_direct ? d_lit      : enc_tok_literal;
    wire [8:0]         dec_tok_length   = sel_direct ? d_len      : enc_tok_length;
    wire [ADDR_W-1:0]  dec_tok_distance = sel_direct ? d_dist     : enc_tok_distance;
    wire               dec_tok_last     = sel_direct ? d_last     : enc_tok_last;

    // ---------------- decoder (DUT) ----------------
    wire               out_valid;
    reg                out_ready = 1'b0;
    wire [7:0]         out_data;
    wire               out_last;
    wire               dec_busy;
    wire               dec_err;
    wire [31:0]        dec_cycles;

    lz77_decoder #(.ADDR_W(ADDR_W), .MAX_LEN(MAX_LEN)) dec (
        .clk(clk), .rst_n(rst_n),
        .tok_valid(dec_tok_valid), .tok_ready(dec_tok_ready),
        .tok_is_match(dec_tok_is_match), .tok_literal(dec_tok_literal),
        .tok_length(dec_tok_length), .tok_distance(dec_tok_distance), .tok_last(dec_tok_last),
        .out_valid(out_valid), .out_ready(out_ready), .out_data(out_data), .out_last(out_last),
        .busy(dec_busy), .err(dec_err), .cycle_cnt(dec_cycles)
    );

    // ---------------- dữ liệu, bộ đếm, scoreboard ----------------
    reg [7:0] src [0:DEPTH-1];                    // dữ liệu gốc / dữ liệu mong đợi
    reg [7:0] rx  [0:DEPTH+300];                  // byte decoder đưa ra (dư chỗ cho test lỗi)
    integer   seed = 32'h2468_ace0;
    integer   rx_n, last_cnt;
    integer   n_lit, n_match, match_bytes;
    integer   errors = 0;
    integer   tests  = 0;
    reg       blk_done;
    reg       bp_en = 1'b0;                       // 1: backpressure ngẫu nhiên ở đầu ra

    // out_ready: luôn 1, hoặc ngẫu nhiên khi bp_en
    always @(posedge clk) begin
        if (bp_en) out_ready <= (($random(seed) & 3) != 0);   // ~75% sẵn sàng
        else       out_ready <= 1'b1;
    end

    // Monitor byte ra
    always @(posedge clk) begin
        if (out_valid && out_ready) begin
            if (rx_n < DEPTH + 300) rx[rx_n] = out_data;
            rx_n = rx_n + 1;
            if (out_last) begin
                last_cnt = last_cnt + 1;
                blk_done = 1'b1;
            end
        end
    end

    // Monitor token vào decoder (thống kê)
    always @(posedge clk) begin
        if (dec_tok_valid && dec_tok_ready) begin
            if (dec_tok_is_match) begin
                n_match     = n_match + 1;
                match_bytes = match_bytes + dec_tok_length;
            end else begin
                n_lit = n_lit + 1;
            end
        end
    end

    //========================================================================
    // Các task chung
    //========================================================================
    task reset_counters;
        input integer bp;
        begin
            rx_n = 0; last_cnt = 0; blk_done = 1'b0;
            n_lit = 0; n_match = 0; match_bytes = 0;
            bp_en = (bp != 0);
        end
    endtask

    // Kiểm tra kết quả một block
    //   check_data = 1: so từng byte với src[0..n-1]; 0: chỉ kiểm tra số byte
    //   expect_err : giá trị mong đợi của cờ err
    task check_block;
        input integer         n;
        input integer         check_data;
        input                 expect_err;
        input integer         min_mb;            // số byte tối thiểu phải được match phủ
        input [8*24-1:0]      name;
        integer k, tmo, bad;
        begin
            tests = tests + 1;
            tmo = 0;
            while (!blk_done && tmo < 2_000_000) begin
                @(posedge clk);
                tmo = tmo + 1;
            end
            repeat (3) @(posedge clk);

            bad = 0;
            if (!blk_done) begin
                $display("  [ERR] TIMEOUT: decoder khong dua ra out_last");
                bad = 1;
            end else begin
                if (rx_n != n) begin
                    $display("  [ERR] sai so byte: mong doi=%0d, nhan=%0d", n, rx_n);
                    bad = 1;
                end else if (check_data != 0) begin
                    for (k = 0; k < n && !bad; k = k + 1)
                        if (rx[k] !== src[k]) begin
                            $display("  [ERR] byte %0d khac: goc=%02h, giai nen=%02h", k, src[k], rx[k]);
                            bad = 1;
                        end
                end
                if (last_cnt != 1) begin
                    $display("  [ERR] out_last xuat hien %0d lan (phai la 1)", last_cnt);
                    bad = 1;
                end
                if (dec_err !== expect_err) begin
                    $display("  [ERR] co err = %b, mong doi %b", dec_err, expect_err);
                    bad = 1;
                end
                if (dec_busy) begin
                    $display("  [ERR] decoder van busy sau out_last");
                    bad = 1;
                end
                if (match_bytes < min_mb) begin
                    $display("  [ERR] nen kem: match chi phu %0d B, yeu cau >= %0d B", match_bytes, min_mb);
                    bad = 1;
                end
            end
            if (bad) errors = errors + 1;
            $display("[%s] n=%5d lit=%5d match=%4d (phu %5d B)  dec %6d cyc  %s",
                     name, n, n_lit, n_match, match_bytes, dec_cycles, bad ? "FAIL" : "PASS");
        end
    endtask

    //========================================================================
    // PHẦN A: đưa token viết tay
    //========================================================================
    task send_tok;
        input                m;
        input [7:0]          lit;
        input [8:0]          len;
        input [ADDR_W-1:0]   dist;
        input                last;
        begin
            d_valid <= 1'b1; d_is_match <= m; d_lit <= lit;
            d_len <= len; d_dist <= dist; d_last <= last;
            @(posedge clk);
            while (!dec_tok_ready) @(posedge clk);      // handshake xảy ra ở cạnh này
            d_valid <= 1'b0; d_last <= 1'b0;
        end
    endtask

    task put_str;                                       // gán chuỗi mong đợi vào src[]
        input [8*16-1:0] s;
        input integer    n;
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) src[i] = s[8*(n-1-i) +: 8];
        end
    endtask

    //========================================================================
    // PHẦN B: sinh dữ liệu + chạy round trip
    //========================================================================
    integer g;

    task gen_const;
        input integer n;
        input [7:0]   v;
        begin for (g = 0; g < n; g = g + 1) src[g] = v; end
    endtask

    task gen_random;
        input integer n;
        begin for (g = 0; g < n; g = g + 1) src[g] = $random(seed); end
    endtask

    task gen_period;
        input integer n;
        input integer p;
        begin
            for (g = 0; g < p && g < n; g = g + 1) src[g] = $random(seed);
            for (g = p; g < n; g = g + 1) src[g] = src[g - p];
        end
    endtask

    task gen_text;
        input integer n;
        reg [8*44-1:0] s;
        integer idx;
        begin
            s = "the quick brown fox jumps over the lazy dog ";
            for (g = 0; g < n; g = g + 1) begin
                idx = g % 44;
                src[g] = s[8*(43-idx) +: 8];
                if (($random(seed) & 63) == 0) src[g] = "A" + ($random(seed) & 15);
            end
        end
    endtask

    integer mp, ml, md, mk;
    task gen_mixed;
        input integer n;
        begin
            mp = 0;
            while (mp < n) begin
                if (mp < 8 || ($random(seed) & 3) == 0) begin
                    src[mp] = $random(seed);
                    mp = mp + 1;
                end else begin
                    ml = 3 + (($random(seed) & 32'h7fff_ffff) % 60);
                    md = 1 + (($random(seed) & 32'h7fff_ffff) % mp);
                    for (mk = 0; mk < ml && mp < n; mk = mk + 1) begin
                        src[mp] = src[mp - md];
                        mp = mp + 1;
                    end
                end
            end
        end
    endtask

    task run_rt;
        input integer       n;
        input integer       gap;                    // 1: chèn khoảng trống ngẫu nhiên đầu vào
        input integer       bp;                     // 1: backpressure ngẫu nhiên đầu ra
        input integer       min_mb;
        input [8*24-1:0]    name;
        integer k;
        begin
            sel_direct = 1'b0;
            reset_counters(bp);
            for (k = 0; k < n; k = k + 1) begin
                if (gap != 0 && (($random(seed) & 3) == 0)) begin
                    in_valid <= 1'b0;
                    @(posedge clk);
                end
                in_valid <= 1'b1;
                in_data  <= src[k];
                in_last  <= (k == n - 1);
                @(posedge clk);
                while (!in_ready) @(posedge clk);
            end
            in_valid <= 1'b0;
            in_last  <= 1'b0;
            check_block(n, 1, 1'b0, min_mb, name);
            $display("      (encoder %0d cyc, decoder %0d cyc)", enc_cycles, dec_cycles);
        end
    endtask

    //========================================================================
    // Kịch bản
    //========================================================================
    integer t, sz;
    initial begin
        $dumpfile("tb_lz77_decoder.vcd");
        $dumpvars(0, tb_lz77_decoder);

        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (3) @(posedge clk);

        $display("==== PHAN A: token viet tay ====");
        sel_direct = 1'b1;

        // A1: abracadabra = a b r a c a d + Match(4,7)
        put_str("abracadabra", 11);
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(0,"b",0,0,0); send_tok(0,"r",0,0,0);
        send_tok(0,"a",0,0,0); send_tok(0,"c",0,0,0); send_tok(0,"a",0,0,0);
        send_tok(0,"d",0,0,0); send_tok(1,8'd0,9'd4,12'd7,1);
        check_block(11, 1, 1'b0, 4, "abracadabra");

        // A2: overlap distance=1: a + Match(7,1)
        put_str("aaaaaaaa", 8);
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(1,8'd0,9'd7,12'd1,1);
        check_block(8, 1, 1'b0, 7, "aaaaaaaa overlap d=1");

        // A3: overlap distance=2: a b + Match(6,2)
        put_str("abababab", 8);
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(0,"b",0,0,0); send_tok(1,8'd0,9'd6,12'd2,1);
        check_block(8, 1, 1'b0, 6, "abababab overlap d=2");

        // A4: block 1 literal
        put_str("Z", 1);
        reset_counters(0);
        send_tok(0,"Z",0,0,1);
        check_block(1, 1, 1'b0, 0, "1 literal");

        // A5: match dài tối đa 258, distance 1 (q + Match(258,1))
        gen_const(259, "q");
        reset_counters(0);
        send_tok(0,"q",0,0,0); send_tok(1,8'd0,9'd258,12'd1,1);
        check_block(259, 1, 1'b0, 258, "Match 258 (max len)");

        // A6: nhiều match nối tiếp: abc + Match(3,3) + Match(6,6) -> abc abc abcabc
        put_str("abcabcabcabc", 12);
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(0,"b",0,0,0); send_tok(0,"c",0,0,0);
        send_tok(1,8'd0,9'd3,12'd3,0); send_tok(1,8'd0,9'd6,12'd6,1);
        check_block(12, 1, 1'b0, 9, "match noi tiep");

        // A7: token SAI: distance 5 > so byte da giai nen (1) -> err = 1, khong duoc treo
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(1,8'd0,9'd3,12'd5,1);
        check_block(4, 0, 1'b1, 0, "token sai (dist qua xa)");

        // A8: block hop le ngay sau block loi -> err phai ve 0
        put_str("abracadabra", 11);
        reset_counters(0);
        send_tok(0,"a",0,0,0); send_tok(0,"b",0,0,0); send_tok(0,"r",0,0,0);
        send_tok(0,"a",0,0,0); send_tok(0,"c",0,0,0); send_tok(0,"a",0,0,0);
        send_tok(0,"d",0,0,0); send_tok(1,8'd0,9'd4,12'd7,1);
        check_block(11, 1, 1'b0, 4, "phuc hoi sau loi");

        $display("==== PHAN B: round trip encoder -> decoder ====");

        for (t = 0; t < 15; t = t + 1) src[t] = "a" + (t % 3);
        run_rt(15, 0, 0, 12, "abcabc x5");

        src[0] = 8'h41;                                   run_rt(1, 0, 0, 0, "1 byte");
        src[0] = 8'h41; src[1] = 8'h42;                   run_rt(2, 0, 0, 0, "2 byte");
        src[0] = 8'h61; src[1] = 8'h61; src[2] = 8'h61;   run_rt(3, 0, 0, 0, "aaa (3 byte)");

        gen_const(100, 8'h00);     run_rt(100,  0, 0, 99,   "100 x 0x00");
        gen_const(1000, 8'hFF);    run_rt(1000, 0, 0, 990,  "1000 x 0xFF");
        gen_period(500, 2);        run_rt(500,  0, 0, 490,  "chu ky 2");
        gen_period(2000, 37);      run_rt(2000, 0, 0, 1900, "chu ky 37");
        gen_text(2000);            run_rt(2000, 0, 0, 1500, "van ban 2000B");
        gen_text(2000);            run_rt(2000, 1, 1, 1500, "van ban + gap + bp");
        gen_random(1000);          run_rt(1000, 0, 0, 0,    "random 1000B");
        gen_mixed(3000);           run_rt(3000, 0, 0, 2000, "mixed 3000B");
        gen_mixed(3000);           run_rt(3000, 1, 1, 2000, "mixed + gap + bp");
        gen_mixed(DEPTH);          run_rt(DEPTH, 0, 0, 3000, "mixed full block");
        gen_const(DEPTH, 8'h5A);   run_rt(DEPTH, 1, 1, 4000, "const full + gap + bp");

        for (t = 0; t < 20; t = t + 1) begin
            sz = 1 + (($random(seed) & 32'h7fff_ffff) % DEPTH);
            case (t % 3)
                0: gen_mixed(sz);
                1: gen_text(sz);
                2: gen_random(sz);
            endcase
            run_rt(sz, t & 1, (t >> 1) & 1,
                   ((t % 3 != 2) && (sz >= 500)) ? sz / 2 : 0, "block ngau nhien");
        end

        $display("==================================");
        if (errors == 0) $display("KET QUA: ALL %0d TESTS PASSED", tests);
        else             $display("KET QUA: FAILED - %0d loi / %0d test", errors, tests);
        $finish;
    end

    // watchdog toàn cục
    initial begin
        #2_000_000_000;
        $display("WATCHDOG: mo phong chay qua lau");
        $finish;
    end

endmodule
