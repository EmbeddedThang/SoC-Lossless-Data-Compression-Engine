`timescale 1ns/1ps

module crc32_tb;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    reg clear = 1'b0;
    reg data_valid = 1'b0;
    reg [7:0] data_in = 8'h00;
    wire [31:0] crc_out;

    reg [7:0] test_data [0:8];
    integer k;

    crc32 dut (
        .clk(clk),
        .reset_n(reset_n),
        .clear(clear),
        .data_valid(data_valid),
        .data_in(data_in),
        .crc_out(crc_out)
    );

    initial begin
        test_data[0] = "1";
        test_data[1] = "2";
        test_data[2] = "3";
        test_data[3] = "4";
        test_data[4] = "5";
        test_data[5] = "6";
        test_data[6] = "7";
        test_data[7] = "8";
        test_data[8] = "9";

        // Reset
        repeat (2) @(posedge clk);
        reset_n = 1'b1;
        @(posedge clk);

        // Send ASCII string "123456789", one byte per clock.
        for (k = 0; k < 9; k = k + 1) begin
            data_in = test_data[k];
            data_valid = 1'b1;
            @(posedge clk);
        end
        data_valid = 1'b0;
        #1;

        $display("Calculated CRC = 0x%08X", crc_out);
        if (crc_out === 32'hCBF43926)
            $display("TEST PASS");
        else
            $display("TEST FAIL: expected 0xCBF43926");

        if (crc_out !== 32'hCBF43926)
            $fatal(1, "CRC test failed");

        $finish;
    end

endmodule
