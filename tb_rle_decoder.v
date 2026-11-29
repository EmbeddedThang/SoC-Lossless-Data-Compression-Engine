`timescale 1ns/1ps
// Self-checking simulation; deterministic random gaps and backpressure.
module tb_rle_decoder;
    reg clk=0, rst_n=0;
    always #10 clk=~clk;
    reg in_valid=0, in_last=0;
    reg [7:0] in_data=0;
    wire in_ready, out_valid, out_last, busy;
    wire [7:0] out_data;
    reg out_ready=0;
    reg force_stall=0;
    wire [31:0] cycle_cnt;
    wire error;
    rle_decoder dut(.clk(clk),.rst_n(rst_n),.in_valid(in_valid),.in_ready(in_ready),
        .in_data(in_data),.in_last(in_last),.out_valid(out_valid),.out_ready(out_ready),
        .out_data(out_data),.out_last(out_last),.busy(busy),.error(error),.cycle_cnt(cycle_cnt));
    reg [7:0] src[0:8191], packed_bytes[0:16383], expected[0:16383];
    integer n, pn, en, received=0, tests=0, i, j, k, r, count;
    integer ready_seed=32'h144123, gap_seed=32'h234567, data_seed=32'habcdef;
    reg finished=0, stalled=0;
    reg [7:0] held_data;
    reg held_last;
    always @(negedge clk) begin
        if (!rst_n || force_stall) out_ready <= 0;
        else out_ready <= (($random(ready_seed) & 3) != 0);
    end
    always @(posedge clk) begin
        if (!rst_n) stalled=0;
        else begin
            if (stalled && (!out_valid || out_data !== held_data || out_last !== held_last))
                $fatal(1,"Output changed while stalled");
            stalled=out_valid && !out_ready;
            held_data=out_data; held_last=out_last;
            if (out_valid && out_ready) begin
                if (received >= en) $fatal(1,"Unexpected output byte");
                if (out_data !== expected[received])
                    $fatal(1,"Byte %0d: got %02x expected %02x",received,out_data,expected[received]);
                if (out_last !== (received == en-1)) $fatal(1,"Incorrect out_last");
                received=received+1;
                if (out_last) finished=1;
            end
        end
    end
    task send_byte;
        input [7:0] b;
        input last;
        integer gap;
        begin
            gap=$random(gap_seed) & 3;
            repeat(gap) @(negedge clk);
            in_valid=1; in_data=b; in_last=last;
            @(posedge clk);
            while (!in_ready) @(posedge clk);
            @(negedge clk); in_valid=0; in_last=0;
        end
    endtask
    task reset_dut;
        begin
            @(negedge clk); rst_n=0; in_valid=0; in_last=0;
            repeat(3) @(negedge clk);
            received=0; finished=0; rst_n=1;
        end
    endtask
    task reference_encode;
        begin
            pn=0; j=0;
            while(j<n) begin
                count=1;
                while(j+count<n && count<255 && src[j+count] == src[j]) count=count+1;
                packed_bytes[pn]=count; packed_bytes[pn+1]=src[j];
                pn=pn+2; j=j+count;
            end
        end
    endtask
    task run_case;
        begin
            reference_encode;
            en=n; for(j=0;j<en;j=j+1) expected[j]=src[j];
            received=0; finished=0;
            for(k=0;k<pn;k=k+1) send_byte(packed_bytes[k],k==pn-1);
            wait(finished);
            @(negedge clk);
            if(received!=en || busy) $fatal(1,"Block did not finish cleanly");
            if(error) $fatal(1,"Unexpected decoder error");
            tests=tests+1;
            $display("PASS block %0d: original=%0d compressed=%0d cycles=%0d", tests,n,pn,cycle_cnt);
            repeat(3) @(negedge clk);
        end
    endtask
    initial begin
        $dumpfile("tb_rle_decoder.vcd"); $dumpvars(0,tb_rle_decoder);
        en=0; reset_dut;
        // Reset a valid output during a sustained stall.
        force_stall=1;
        send_byte(8'd3,0); send_byte(8'h42,1);
        wait(out_valid); repeat(6) @(negedge clk);
        reset_dut; force_stall=0;
        repeat(3) @(negedge clk);
        if(out_valid || busy) $fatal(1,"Stale output after reset");
        // Reset an unfinished block, then verify recovery on the next block.
        send_byte(8'd3,0); reset_dut;
        // Invalid count, discard through last, then automatic recovery.
        send_byte(0,0); send_byte(8'h42,1);
        @(negedge clk); if(!error || busy) $fatal(1,"Zero count not rejected");
        send_byte(8'd5,1);
        @(negedge clk); if(!error || busy) $fatal(1,"Odd block not rejected");
        // Reset while output is stalled; no stale bytes may escape reset.
        @(negedge clk); rst_n=0;
        repeat(2) @(negedge clk);
        rst_n=1;

        for(i=0;i<80;i=i+1) begin
            case(i)
                0:n=1; 1:n=2; 2:n=254; 3:n=255; 4:n=256;
                5:n=510; 6:n=511; 7:n=4096; 8:n=4096; 9:n=256;
                default:n=1+($random(data_seed)&1023);
            endcase
            for(r=0;r<n;r=r+1) begin
                if(i<8) src[r]=8'hAA;
                else if(i==8) src[r]=r&1;
                else if(i==9) src[r]=r;
                else if(i%3==0) src[r]=$random(data_seed);
                else if(i%3==1) src[r]=(r/37)%4;
                else src[r]=($random(data_seed)&3);
            end
            run_case;
        end
        $display("PASS tb_rle_decoder: %0d blocks",tests); $finish;
    end
    initial begin #50000000; $fatal(1,"Timeout"); end
endmodule
