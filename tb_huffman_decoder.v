`timescale 1ns/1ps
//============================================================================
// tb_huffman_decoder.v - Testbench tu kiem tra cho huffman_decoder
//
// CACH KIEM TRA:
//   1. Ket noi truc tiep phan cung: huffman_encoder -> huffman_decoder (end-to-end)
//      qua giao dien valid/ready, kiem tra 28 kich ban da dang (1B, 2B, 3B,
//      du lieu hang, lech tan suat, van ban, 256 ky tu, ngau nhien, full 4096B,
//      va nhieu block lien tiep voi gap o dau vao + backpressure o dau ra).
//   2. Kiem tra doc lap (standalone) voi vector nen tao san (khong qua encoder)
//      de xac nhan giai ma chinh xac khi dung doc lap.
//   3. Kiem tra phat hien loi & phuc hoi khi nhan goi tin loi (malformed header)
//      roi tiep tuc giai ma dung block hop le ke tiep.
//
// Chay tren ModelSim/Questa:
//   vlib work
//   vlog huffman_encoder.v huffman_decoder.v tb_huffman_decoder.v
//   vsim -c tb_huffman_decoder -do "run -all; quit"
//============================================================================
module tb_huffman_decoder;

    parameter ADDR_W = 12;
    parameter DEPTH  = (1 << ADDR_W);

    // ---------------- clock / reset ----------------
    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    // ---------------- che do chay: 0 = encoder->decoder, 1 = standalone ----------------
    reg        standalone_mode = 1'b0;
    reg        sa_valid = 1'b0;
    reg  [7:0] sa_data  = 8'd0;
    reg        sa_last  = 1'b0;

    // ---------------- huffman_encoder (tao luong nen chuan) ----------------
    reg        enc_in_valid = 1'b0;
    wire       enc_in_ready;
    reg  [7:0] enc_in_data  = 8'd0;
    reg        enc_in_last  = 1'b0;

    wire        enc_out_valid;
    wire        enc_out_ready;
    wire [7:0]  enc_out_data;
    wire        enc_out_last;
    wire        enc_busy;
    wire [31:0] enc_cycle_cnt;

    huffman_encoder #(
        .ADDR_W  (ADDR_W),
        .MAX_BITS(24)
    ) u_enc (
        .clk(clk), .rst_n(rst_n),
        .in_valid(enc_in_valid), .in_ready(enc_in_ready),
        .in_data(enc_in_data),   .in_last(enc_in_last),
        .out_valid(enc_out_valid), .out_ready(enc_out_ready),
        .out_data(enc_out_data),   .out_last(enc_out_last),
        .busy(enc_busy), .cycle_cnt(enc_cycle_cnt)
    );

    // ---------------- huffman_decoder (DUT) ----------------
    wire        dec_in_valid = standalone_mode ? sa_valid : enc_out_valid;
    wire        dec_in_ready;
    wire [7:0]  dec_in_data  = standalone_mode ? sa_data  : enc_out_data;
    wire        dec_in_last  = standalone_mode ? sa_last  : enc_out_last;

    assign enc_out_ready = standalone_mode ? 1'b0 : dec_in_ready;

    wire        dec_out_valid;
    reg         dec_out_ready = 1'b0;
    wire [7:0]  dec_out_data;
    wire        dec_out_last;
    wire        dec_busy;
    wire        dec_error;
    wire [31:0] dec_cycle_cnt;

    huffman_decoder #(
        .ADDR_W  (ADDR_W),
        .MAX_BITS(24)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .in_valid(dec_in_valid),   .in_ready(dec_in_ready),
        .in_data(dec_in_data),     .in_last(dec_in_last),
        .out_valid(dec_out_valid), .out_ready(dec_out_ready),
        .out_data(dec_out_data),   .out_last(dec_out_last),
        .busy(dec_busy), .error(dec_error), .cycle_cnt(dec_cycle_cnt)
    );

    // ---------------- bo dem & scoreboard ----------------
    reg [7:0] src [0:DEPTH-1];
    reg [7:0] dec [0:DEPTH-1];

    integer seed   = 32'h2026_1129;
    integer comp_n;
    integer dec_n;
    integer errors = 0;
    integer tests  = 0;
    reg     blk_done;
    reg     bp_en  = 1'b0;

    // dec_out_ready: luon 1 hoac ngau nhien ~75% san sang khi bp_en = 1
    always @(posedge clk) begin
        if (bp_en) dec_out_ready <= (($random(seed) & 3) != 0);
        else       dec_out_ready <= 1'b1;
    end

    // dem so byte nen di qua giao dien giua encoder -> decoder
    always @(posedge clk) begin
        if (dec_in_valid && dec_in_ready) begin
            comp_n = comp_n + 1;
        end
    end

    // bat luong byte giai nen ra tu DUT
    always @(posedge clk) begin
        if (dec_out_valid && dec_out_ready) begin
            if (dec_n < DEPTH) begin
                dec[dec_n] = dec_out_data;
                dec_n = dec_n + 1;
            end else begin
                $display("  [ERR] du lieu giai nen vuot qua DEPTH");
                errors = errors + 1;
            end
            if (dec_out_last) blk_done = 1'b1;
        end
    end

    // ---------------- cac task sinh du lieu ----------------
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

    task gen_skewed;
        input integer n;
        integer r;
        begin
            for (g = 0; g < n; g = g + 1) begin
                r = ($random(seed) & 32'h7fff_ffff) % 100;
                if      (r < 50) src[g] = 8'h41;
                else if (r < 75) src[g] = 8'h42;
                else if (r < 90) src[g] = 8'h43;
                else             src[g] = 8'h44 + (r & 3);
            end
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

    task gen_all_syms;
        input integer n;
        begin
            for (g = 0; g < n; g = g + 1) begin
                if (g < 256) src[g] = g[7:0];
                else         src[g] = ($random(seed) & 7);
            end
        end
    endtask

    // ---------------- task chay 1 block end-to-end ----------------
    task run_e2e_block;
        input integer    n;
        input integer    gap;
        input integer    bp;
        input [8*24-1:0] name;
        integer k, tmo, bad;
        begin
            tests = tests + 1;
            standalone_mode = 1'b0;
            comp_n = 0; dec_n = 0; blk_done = 1'b0;
            bp_en = (bp != 0);

            for (k = 0; k < n; k = k + 1) begin
                if (gap != 0 && (($random(seed) & 3) == 0)) begin
                    enc_in_valid <= 1'b0;
                    @(posedge clk);
                end
                enc_in_valid <= 1'b1;
                enc_in_data  <= src[k];
                enc_in_last  <= (k == n - 1);
                @(posedge clk);
                while (!enc_in_ready) @(posedge clk);
            end
            enc_in_valid <= 1'b0;
            enc_in_last  <= 1'b0;

            tmo = 0;
            while (!blk_done && tmo < 500_000) begin
                @(posedge clk);
                tmo = tmo + 1;
            end
            @(posedge clk);
            @(posedge clk);

            bad = 0;
            if (!blk_done) begin
                $display("  [ERR] TIMEOUT (khong thay dec_out_last)");
                bad = 1;
            end else if (dec_error) begin
                $display("  [ERR] dec_error bat len khong mong muon");
                bad = 1;
            end else if (dec_n != n) begin
                $display("  [ERR] sai so byte: goc=%0d, giai nen=%0d", n, dec_n);
                bad = 1;
            end else begin
                for (k = 0; k < n && !bad; k = k + 1)
                    if (dec[k] !== src[k]) begin
                        $display("  [ERR] byte %0d khac: goc=%02h, giai nen=%02h", k, src[k], dec[k]);
                        bad = 1;
                    end
            end

            if (dec_busy || enc_busy) begin
                $display("  [ERR] DUT van busy sau khi xong block");
                bad = 1;
            end

            if (bad) errors = errors + 1;
            $display("[%s] comp=%5d B -> dec=%5d B  %6d cyc (%0d.%02d cyc/B)  %s",
                     name, comp_n, dec_n,
                     dec_cycle_cnt, dec_cycle_cnt / n, ((dec_cycle_cnt * 100) / n) % 100,
                     bad ? "FAIL" : "PASS");
        end
    endtask

    // ---------------- task chay standalone voi vector nen tao san ----------------
    // Chuoi "ABAAC" (5 byte):
    //   'A': freq=3 -> len=1, code=0
    //   'B': freq=1 -> len=2, code=10
    //   'C': freq=1 -> len=2, code=11
    //   Header: orig_len = 0x05, 0x00; nsym_m1 = 0x02;
    //           ('A'=0x41, 1), ('B'=0x42, 2), ('C'=0x43, 2)
    //   Bits: 0_10_0_0_11 = 0100_0110 = 8'h46 (1 byte payload)
    task run_standalone_vector;
        reg [7:0] vec [0:9];
        reg [7:0] exp [0:4];
        integer k, tmo, bad;
        begin
            tests = tests + 1;
            standalone_mode = 1'b1;
            comp_n = 0; dec_n = 0; blk_done = 1'b0;
            bp_en = 1'b1;

            vec[0] = 8'h05; vec[1] = 8'h00; // orig_len = 5
            vec[2] = 8'h02;                 // num_syms = 3
            vec[3] = 8'h41; vec[4] = 8'h01; // 'A', len 1
            vec[5] = 8'h42; vec[6] = 8'h02; // 'B', len 2
            vec[7] = 8'h43; vec[8] = 8'h02; // 'C', len 2
            vec[9] = 8'h46;                 // 0_10_0_0_11_0

            exp[0] = "A"; exp[1] = "B"; exp[2] = "A"; exp[3] = "A"; exp[4] = "C";

            for (k = 0; k < 10; k = k + 1) begin
                if (($random(seed) & 3) == 0) begin
                    sa_valid <= 1'b0;
                    @(posedge clk);
                end
                sa_valid <= 1'b1;
                sa_data  <= vec[k];
                sa_last  <= (k == 9);
                @(posedge clk);
                while (!dec_in_ready) @(posedge clk);
            end
            sa_valid <= 1'b0;
            sa_last  <= 1'b0;

            tmo = 0;
            while (!blk_done && tmo < 10_000) begin
                @(posedge clk);
                tmo = tmo + 1;
            end
            @(posedge clk);
            @(posedge clk);

            bad = 0;
            if (!blk_done || dec_error || dec_n != 5 || dec_busy) bad = 1;
            for (k = 0; k < 5 && !bad; k = k + 1)
                if (dec[k] !== exp[k]) bad = 1;

            if (bad) errors = errors + 1;
            $display("[     standalone 'ABAAC'] comp=%5d B -> dec=%5d B  %6d cyc               %s",
                     comp_n, dec_n, dec_cycle_cnt, bad ? "FAIL" : "PASS");
            standalone_mode = 1'b0;
        end
    endtask

    // ---------------- task kiem tra phat hien loi & phuc hoi ----------------
    task run_error_test;
        reg [7:0] bad_vec [0:4];
        integer k, tmo, bad;
        begin
            tests = tests + 1;
            standalone_mode = 1'b1;
            comp_n = 0; dec_n = 0; blk_done = 1'b0;
            bp_en = 1'b0;

            // Header loi: code_len = 0 (khong hop le)
            bad_vec[0] = 8'h04; bad_vec[1] = 8'h00;
            bad_vec[2] = 8'h00;
            bad_vec[3] = 8'h41; bad_vec[4] = 8'h00;

            for (k = 0; k < 5; k = k + 1) begin
                sa_valid <= 1'b1;
                sa_data  <= bad_vec[k];
                sa_last  <= (k == 4);
                @(posedge clk);
                while (!dec_in_ready) @(posedge clk);
            end
            sa_valid <= 1'b0;
            sa_last  <= 1'b0;

            tmo = 0;
            while (dec_busy && tmo < 5_000) begin
                @(posedge clk);
                tmo = tmo + 1;
            end
            @(posedge clk);

            bad = 0;
            if (!dec_error || dec_busy || dec_n != 0) bad = 1;
            if (bad) errors = errors + 1;
            $display("[    malformed header err] err=%0d  busy=%0d  dec=%0d B                        %s",
                     dec_error, dec_busy, dec_n, bad ? "FAIL" : "PASS");
            standalone_mode = 1'b0;
        end
    endtask

    // ---------------- kich ban test ----------------
    integer t, sz;
    initial begin
        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (3) @(posedge clk);

        $display("==== Huffman decoder testbench ====");

        // 1. Standalone vector & error handling
        run_standalone_vector();
        run_error_test();

        // 2. Phuc hoi va chay end-to-end (encoder -> decoder)
        src[0] = 8'h41;                                 run_e2e_block(1, 0, 0, "1 byte");
        src[0] = 8'h41; src[1] = 8'h42;                 run_e2e_block(2, 0, 0, "2 byte khac nhau");
        src[0] = 8'h61; src[1] = 8'h61; src[2] = 8'h61; run_e2e_block(3, 0, 0, "3 byte giong nhau");

        gen_const(100,  8'h00);                         run_e2e_block(100,  0, 0, "100 x 0x00");
        gen_const(1000, 8'hFF);                         run_e2e_block(1000, 0, 0, "1000 x 0xFF");

        gen_skewed(1000);                               run_e2e_block(1000, 0, 0, "skewed 1000B");
        gen_skewed(2000);                               run_e2e_block(2000, 1, 1, "skewed + gap + bp");

        gen_text(2000);                                 run_e2e_block(2000, 0, 0, "van ban 2000B");
        gen_text(2000);                                 run_e2e_block(2000, 1, 1, "van ban + gap + bp");

        gen_all_syms(1024);                             run_e2e_block(1024, 0, 0, "all 256 symbols");
        gen_random(1000);                               run_e2e_block(1000, 0, 0, "random 1000B");

        gen_text(DEPTH);                                run_e2e_block(DEPTH, 0, 0, "text full 4096B");
        gen_const(DEPTH, 8'h5A);                        run_e2e_block(DEPTH, 1, 1, "const full + gap + bp");

        for (t = 0; t < 15; t = t + 1) begin
            sz = 1 + (($random(seed) & 32'h7fff_ffff) % DEPTH);
            case (t % 3)
                0: gen_skewed(sz);
                1: gen_text(sz);
                2: gen_random(sz);
            endcase
            run_e2e_block(sz, t & 1, (t >> 1) & 1, "block ngau nhien");
        end

        $display("==================================");
        if (errors == 0) $display("KET QUA: ALL %0d TESTS PASSED", tests);
        else             $display("KET QUA: FAILED - %0d loi / %0d test", errors, tests);
        $finish;
    end

    initial begin
        #1_000_000_000;
        $display("WATCHDOG: mo phong chay qua lau");
        $finish;
    end

endmodule
