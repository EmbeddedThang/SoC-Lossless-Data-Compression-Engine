`timescale 1ns/1ps
//============================================================================
// tb_lz77_byte.v  -  Testbench tự kiểm tra cho lz77_byte_encoder / lz77_byte_decoder
//
// PHẦN A: byte nén "vàng" (golden): nén chuỗi cố định, so TỪNG BYTE với kết quả
//         tính tay theo định dạng trong lz77_packer.v.
// PHẦN B: giải nén các luồng byte viết tay (abracadabra, overlap).
// PHẦN C: luồng byte HỎNG (cụt, nhóm rỗng, distance sai): error phải bật,
//         block vẫn được đóng (có out_last), không treo, và block hợp lệ sau
//         đó phải chạy đúng, error về 0.
// PHẦN D: khứ hồi byte -> nén -> giải nén -> so với dữ liệu gốc, có backpressure
//         ngẫu nhiên; in kích thước THẬT của dữ liệu nén (tính theo byte).
//
// CHẠY (Icarus Verilog):
//   iverilog -g2005 -o simb lz77_encoder.v lz77_decoder.v lz77_packer.v \
//            lz77_unpacker.v lz77_byte_encoder.v lz77_byte_decoder.v tb_lz77_byte.v && vvp simb
// ModelSim: vlog <cùng danh sách file>; vsim -c work.tb_lz77_byte -do "run -all; quit"
//============================================================================
module tb_lz77_byte;

    parameter DEPTH = 4096;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    // ---------------- encoder byte ----------------
    reg         e_in_valid = 1'b0;  wire e_in_ready;  reg [7:0] e_in_data = 8'd0;  reg e_in_last = 1'b0;
    wire        e_out_valid;        reg  e_out_ready = 1'b0;  wire [7:0] e_out_data;  wire e_out_last;
    wire        e_busy;             wire [31:0] e_cyc;

    lz77_byte_encoder enc (
        .clk(clk), .rst_n(rst_n),
        .in_valid(e_in_valid), .in_ready(e_in_ready), .in_data(e_in_data), .in_last(e_in_last),
        .out_valid(e_out_valid), .out_ready(e_out_ready), .out_data(e_out_data), .out_last(e_out_last),
        .busy(e_busy), .cycle_cnt(e_cyc)
    );

    // ---------------- decoder byte ----------------
    reg         d_in_valid = 1'b0;  wire d_in_ready;  reg [7:0] d_in_data = 8'd0;  reg d_in_last = 1'b0;
    wire        d_out_valid;        reg  d_out_ready = 1'b0;  wire [7:0] d_out_data;  wire d_out_last;
    wire        d_busy, d_err;      wire [31:0] d_cyc;

    lz77_byte_decoder dec (
        .clk(clk), .rst_n(rst_n),
        .in_valid(d_in_valid), .in_ready(d_in_ready), .in_data(d_in_data), .in_last(d_in_last),
        .out_valid(d_out_valid), .out_ready(d_out_ready), .out_data(d_out_data), .out_last(d_out_last),
        .busy(d_busy), .error(d_err), .cycle_cnt(d_cyc)
    );

    // ---------------- dữ liệu và bộ đếm ----------------
    reg [7:0] src [0:DEPTH-1];                 // dữ liệu gốc / dữ liệu giải nén mong đợi
    reg [7:0] exp [0:63];                      // byte nén mong đợi (golden)
    reg [7:0] mid [0:DEPTH*2];                 // byte nén (đầu ra encoder / đầu vào decoder)
    reg [7:0] rx  [0:DEPTH+300];               // byte giải nén
    integer   seed = 32'h0bad_cafe;
    integer   mid_n, rx_n, e_lasts, d_lasts;
    integer   errors = 0, tests = 0;
    reg       bp = 1'b0;
    reg       pre_bad = 1'b0;                  // loi da phat hien truoc check_dec (vd nen kem)

    always @(posedge clk) begin
        e_out_ready <= bp ? (($random(seed) & 3) != 0) : 1'b1;
        d_out_ready <= bp ? (($random(seed) & 3) != 0) : 1'b1;
        if (e_out_valid && e_out_ready) begin
            mid[mid_n] = e_out_data; mid_n = mid_n + 1;
            if (e_out_last) e_lasts = e_lasts + 1;
        end
        if (d_out_valid && d_out_ready) begin
            if (rx_n < DEPTH + 300) rx[rx_n] = d_out_data;
            rx_n = rx_n + 1;
            if (d_out_last) d_lasts = d_lasts + 1;
        end
    end

    // ---------------- task dùng chung ----------------
    task clr;
        input integer bpmode;
        begin mid_n = 0; rx_n = 0; e_lasts = 0; d_lasts = 0; bp = (bpmode != 0); end
    endtask

    task send_enc;                              // đưa src[0..n-1] vào encoder, chờ out_last
        input integer n;
        input integer gap;
        integer k, tmo;
        begin
            for (k = 0; k < n; k = k + 1) begin
                if (gap != 0 && (($random(seed) & 3) == 0)) begin e_in_valid <= 1'b0; @(posedge clk); end
                e_in_valid <= 1'b1; e_in_data <= src[k]; e_in_last <= (k == n - 1);
                @(posedge clk);
                while (!e_in_ready) @(posedge clk);
            end
            e_in_valid <= 1'b0; e_in_last <= 1'b0;
            tmo = 0;
            while (e_lasts == 0 && tmo < 3000000) begin @(posedge clk); tmo = tmo + 1; end
            repeat (4) @(posedge clk);
        end
    endtask

    task send_dec;                              // đưa mid[0..m-1] vào decoder, chờ out_last
        input integer m;
        input integer gap;
        integer k, tmo;
        begin
            for (k = 0; k < m; k = k + 1) begin
                if (gap != 0 && (($random(seed) & 3) == 0)) begin d_in_valid <= 1'b0; @(posedge clk); end
                d_in_valid <= 1'b1; d_in_data <= mid[k]; d_in_last <= (k == m - 1);
                @(posedge clk);
                while (!d_in_ready) @(posedge clk);
            end
            d_in_valid <= 1'b0; d_in_last <= 1'b0;
            tmo = 0;
            while (d_lasts == 0 && tmo < 3000000) begin @(posedge clk); tmo = tmo + 1; end
            repeat (4) @(posedge clk);
        end
    endtask

    // Kiểm tra kết quả giải nén: n byte mong đợi, cờ error mong đợi, có so dữ liệu hay không
    task check_dec;
        input integer     n;
        input integer     check_data;
        input             expect_err;
        input [8*24-1:0]  name;
        input integer     show_size;           // in thêm kích thước nén
        integer k, bad;
        begin
            tests = tests + 1; bad = pre_bad ? 1 : 0;
            if (d_lasts == 0) begin $display("  [ERR] TIMEOUT: decoder khong dua ra out_last"); bad = 1; end
            else begin
                if (rx_n != n) begin $display("  [ERR] sai so byte: mong doi=%0d, nhan=%0d", n, rx_n); bad = 1; end
                else if (check_data != 0)
                    for (k = 0; k < n && !bad; k = k + 1)
                        if (rx[k] !== src[k]) begin
                            $display("  [ERR] byte %0d khac: goc=%02h, giai nen=%02h", k, src[k], rx[k]); bad = 1;
                        end
                if (d_lasts != 1) begin $display("  [ERR] out_last giai nen xuat hien %0d lan", d_lasts); bad = 1; end
                if (d_err !== expect_err) begin $display("  [ERR] error = %b, mong doi %b", d_err, expect_err); bad = 1; end
                if (d_busy) begin $display("  [ERR] decoder van busy"); bad = 1; end
            end
            if (bad) errors = errors + 1;
            if (show_size != 0)
                $display("[%s] n=%5d -> nen %5d B (%3d%%)  enc %6d cyc  dec %6d cyc  %s",
                         name, n, mid_n, (n > 0) ? (mid_n * 100 / n) : 0, e_cyc, d_cyc, bad ? "FAIL" : "PASS");
            else
                $display("[%s] n=%5d  %s", name, n, bad ? "FAIL" : "PASS");
        end
    endtask

    task put_exp;
        input [8*16-1:0] s;
        input integer    n;
        integer i;
        begin for (i = 0; i < n; i = i + 1) src[i] = s[8*(n-1-i) +: 8]; end
    endtask

    // ---------------- sinh dữ liệu ----------------
    integer g, mp, ml, md, mk;
    task gen_const;  input integer n; input [7:0] v; begin for (g = 0; g < n; g = g + 1) src[g] = v; end endtask
    task gen_random; input integer n; begin for (g = 0; g < n; g = g + 1) src[g] = $random(seed); end endtask
    task gen_period; input integer n; input integer p; begin
        for (g = 0; g < p && g < n; g = g + 1) src[g] = $random(seed);
        for (g = p; g < n; g = g + 1) src[g] = src[g - p]; end endtask
    task gen_text; input integer n; reg [8*44-1:0] s; integer idx; begin
        s = "the quick brown fox jumps over the lazy dog ";
        for (g = 0; g < n; g = g + 1) begin
            idx = g % 44; src[g] = s[8*(43-idx) +: 8];
            if (($random(seed) & 63) == 0) src[g] = "A" + ($random(seed) & 15);
        end end endtask
    task gen_mixed; input integer n; begin
        mp = 0;
        while (mp < n) begin
            if (mp < 8 || ($random(seed) & 3) == 0) begin src[mp] = $random(seed); mp = mp + 1; end
            else begin
                ml = 3 + (($random(seed) & 32'h7fff_ffff) % 60);
                md = 1 + (($random(seed) & 32'h7fff_ffff) % mp);
                for (mk = 0; mk < ml && mp < n; mk = mk + 1) begin src[mp] = src[mp - md]; mp = mp + 1; end
            end
        end end endtask

    // Khứ hồi: dữ liệu -> encoder byte -> (mid) -> decoder byte -> so với dữ liệu gốc
    task run_rt;
        input integer     n;
        input integer     gap;
        input integer     bpmode;
        input integer     max_pct;              // kích thước nén tối đa cho phép (% của n), 0 = không kiểm tra
        input [8*24-1:0]  name;
        integer k, ebad;
        begin
            clr(bpmode);
            send_enc(n, gap);
            ebad = 0; pre_bad = 1'b0;
            if (e_lasts != 1) begin $display("  [ERR] encoder: out_last = %0d lan", e_lasts); ebad = 1; end
            if (max_pct != 0 && (mid_n * 100 / n) > max_pct) begin
                $display("  [ERR] nen kem: %0d B tren %0d B (%0d%%), yeu cau <= %0d%%", mid_n, n, mid_n*100/n, max_pct); ebad = 1;
            end
            rx_n = 0; d_lasts = 0;
            send_dec(mid_n, gap);
            pre_bad = (ebad != 0);
            check_dec(n, 1, 1'b0, name, 1);
            pre_bad = 1'b0;
        end
    endtask

    //========================================================================
    integer t, sz;
    initial begin
        $dumpfile("tb_lz77_byte.vcd");
        $dumpvars(0, tb_lz77_byte);
        repeat (5) @(posedge clk); rst_n <= 1'b1; repeat (3) @(posedge clk);

        //---------------- PHẦN A: byte nén vàng ----------------
        $display("==== PHAN A: byte nen vang (golden) ====");
        // "abcabcabcabcabc" -> a b c Match(12,3): co = 0x08; 08 61 62 63 09 03 00
        for (t = 0; t < 15; t = t + 1) src[t] = "a" + (t % 3);
        clr(0); send_enc(15, 0);
        tests = tests + 1;
        exp[0]=8'h08; exp[1]=8'h61; exp[2]=8'h62; exp[3]=8'h63; exp[4]=8'h09; exp[5]=8'h03; exp[6]=8'h00;
        begin : golden1
            integer k, bad; bad = 0;
            if (mid_n != 7) begin $display("  [ERR] kich thuoc nen = %0d, mong doi 7", mid_n); bad = 1; end
            else for (k = 0; k < 7; k = k + 1)
                if (mid[k] !== exp[k]) begin $display("  [ERR] byte nen %0d = %02h, mong doi %02h", k, mid[k], exp[k]); bad = 1; end
            if (e_lasts != 1) begin $display("  [ERR] out_last = %0d lan", e_lasts); bad = 1; end
            if (bad) errors = errors + 1;
            $display("[golden abcabc x5 -> 08 61 62 63 09 03 00] %s", bad ? "FAIL" : "PASS");
        end
        // 1 byte 'A' -> co 0x00, 'A'
        src[0] = 8'h41; clr(0); send_enc(1, 0);
        tests = tests + 1;
        begin : golden2
            integer bad; bad = 0;
            if (mid_n != 2 || mid[0] !== 8'h00 || mid[1] !== 8'h41 || e_lasts != 1) begin
                $display("  [ERR] 1 byte: nen %0d B (%02h %02h), last=%0d", mid_n, mid[0], mid[1], e_lasts); bad = 1; end
            if (bad) errors = errors + 1;
            $display("[golden 1 byte 'A' -> 00 41] %s", bad ? "FAIL" : "PASS");
        end

        //---------------- PHẦN B: giải nén luồng viết tay ----------------
        $display("==== PHAN B: giai nen luong byte viet tay ====");
        // abracadabra: a b r a c a d Match(4,7): co 0x80; 80 61 62 72 61 63 61 64 01 07 00
        mid[0]=8'h80; mid[1]=8'h61; mid[2]=8'h62; mid[3]=8'h72; mid[4]=8'h61; mid[5]=8'h63;
        mid[6]=8'h61; mid[7]=8'h64; mid[8]=8'h01; mid[9]=8'h07; mid[10]=8'h00;
        put_exp("abracadabra", 11); clr(0); send_dec(11, 0);
        check_dec(11, 1, 1'b0, "abracadabra", 0);

        // aaaaaaaa: a Match(7,1): co 0x02; 02 61 04 01 00
        mid[0]=8'h02; mid[1]=8'h61; mid[2]=8'h04; mid[3]=8'h01; mid[4]=8'h00;
        put_exp("aaaaaaaa", 8); clr(0); send_dec(5, 0);
        check_dec(8, 1, 1'b0, "aaaaaaaa overlap d=1", 0);

        // hai nhom: 8 literal 'a'..'h' (co 0x00) + nhom 2: Match(3,8) (co 0x01) -> abcdefghabc
        mid[0]=8'h00; mid[1]="a"; mid[2]="b"; mid[3]="c"; mid[4]="d"; mid[5]="e"; mid[6]="f"; mid[7]="g"; mid[8]="h";
        mid[9]=8'h01; mid[10]=8'h00; mid[11]=8'h08; mid[12]=8'h00;
        put_exp("abcdefghabc", 11); clr(0); send_dec(13, 0);
        check_dec(11, 1, 1'b0, "hai nhom (8 + 1 token)", 0);

        //---------------- PHẦN C: luồng byte hỏng ----------------
        $display("==== PHAN C: luong byte hong (error phai bat, khong treo) ====");
        // nhom rong: chi co 1 byte co va in_last
        mid[0]=8'h80; clr(0); send_dec(1, 0);
        check_dec(3, 0, 1'b1, "nhom rong (last o byte co)", 0);

        // match bi cut: co 0x02, 'a', len-3 = 4 (in_last o day, thieu 2 byte distance)
        mid[0]=8'h02; mid[1]=8'h61; mid[2]=8'h04; clr(0); send_dec(3, 0);
        check_dec(4, 0, 1'b1, "match bi cut", 0);

        // match cut o byte distance thap
        mid[0]=8'h02; mid[1]=8'h61; mid[2]=8'h04; mid[3]=8'h01; clr(0); send_dec(4, 0);
        check_dec(4, 0, 1'b1, "match cut o distance", 0);

        // distance vuot so byte da giai nen: co 0x01, Match(3, 2) dau block
        mid[0]=8'h01; mid[1]=8'h00; mid[2]=8'h02; mid[3]=8'h00; clr(0); send_dec(4, 0);
        check_dec(3, 0, 1'b1, "distance qua xa", 0);

        // distance >= 2^ADDR_W: co 0x02, 'a', Match(3, 0x2000)
        mid[0]=8'h02; mid[1]=8'h61; mid[2]=8'h00; mid[3]=8'h00; mid[4]=8'h20; clr(0); send_dec(5, 0);
        check_dec(4, 0, 1'b1, "distance ngoai pham vi", 0);

        // phuc hoi: block hop le ngay sau cac loi, error phai ve 0
        mid[0]=8'h80; mid[1]=8'h61; mid[2]=8'h62; mid[3]=8'h72; mid[4]=8'h61; mid[5]=8'h63;
        mid[6]=8'h61; mid[7]=8'h64; mid[8]=8'h01; mid[9]=8'h07; mid[10]=8'h00;
        put_exp("abracadabra", 11); clr(0); send_dec(11, 0);
        check_dec(11, 1, 1'b0, "phuc hoi sau loi", 0);

        //---------------- PHẦN D: khứ hồi ----------------
        $display("==== PHAN D: khu hoi byte -> nen -> giai nen ====");
        for (t = 0; t < 15; t = t + 1) src[t] = "a" + (t % 3);
        run_rt(15, 0, 0, 0, "abcabc x5");
        src[0] = 8'h41;                                   run_rt(1, 0, 0, 0, "1 byte");
        src[0] = 8'h41; src[1] = 8'h42;                   run_rt(2, 0, 0, 0, "2 byte");
        gen_const(100, 8'h00);      run_rt(100,  0, 0, 10,  "100 x 0x00");
        gen_const(1000, 8'hFF);     run_rt(1000, 0, 0, 3,   "1000 x 0xFF");
        gen_period(500, 2);         run_rt(500,  0, 0, 5,   "chu ky 2");
        gen_period(2000, 37);       run_rt(2000, 0, 0, 10,  "chu ky 37");
        gen_text(2000);             run_rt(2000, 0, 0, 30,  "van ban 2000B");
        gen_text(2000);             run_rt(2000, 1, 1, 30,  "van ban + gap + bp");
        gen_random(1000);           run_rt(1000, 0, 0, 113, "random 1000B");
        gen_mixed(3000);            run_rt(3000, 0, 0, 55,  "mixed 3000B");
        gen_mixed(3000);            run_rt(3000, 1, 1, 55,  "mixed + gap + bp");
        gen_mixed(DEPTH);           run_rt(DEPTH, 0, 0, 55, "mixed full block");
        gen_random(DEPTH);          run_rt(DEPTH, 1, 1, 113, "random full block (xau nhat)");
        gen_const(DEPTH, 8'h5A);    run_rt(DEPTH, 1, 1, 3,  "const full + gap + bp");

        for (t = 0; t < 20; t = t + 1) begin
            sz = 1 + (($random(seed) & 32'h7fff_ffff) % DEPTH);
            case (t % 3)
                0: gen_mixed(sz);
                1: gen_text(sz);
                2: gen_random(sz);
            endcase
            run_rt(sz, t & 1, (t >> 1) & 1, 0, "block ngau nhien");
        end

        $display("==================================");
        if (errors == 0) $display("KET QUA: ALL %0d TESTS PASSED", tests);
        else             $display("KET QUA: FAILED - %0d loi / %0d test", errors, tests);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("WATCHDOG: mo phong chay qua lau");
        $finish;
    end

endmodule
