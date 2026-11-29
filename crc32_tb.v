
`timescale 1ns/1ps

module crc32_tb;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    reg clear = 1'b0;
    reg data_valid = 1'b0;
    reg [7:0] data_in = 8'h00;
    wire [31:0] crc_out;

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

        // Reset
        repeat (2) @(negedge clk);
        reset_n = 1'b1;

        // Send ASCII characters '1' to '9'
        for (k = 0; k < 9; k = k + 1) begin
            @(negedge clk);
            data_in = 8'h31 + k;
            data_valid = 1'b1;
        end

        // Stop sending data
        @(negedge clk);
        data_valid = 1'b0;
        data_in = 8'h00;

        // Wait for final CRC update
        @(posedge clk);
        #1;

        $display("--------------------------------");
        $display("Calculated CRC = 0x%08X", crc_out);
        $display("Expected CRC   = 0xCBF43926");
        $display("--------------------------------");

        if (crc_out === 32'hCBF43926)
            $display("TEST PASS");
        else
            $display("TEST FAIL");

        if (crc_out !== 32'hCBF43926)
            $fatal(1, "CRC test failed");

        $finish;
    end

endmodule
