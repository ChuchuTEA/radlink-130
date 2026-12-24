// Two uses of the chip, to know how much power it takes: waiting for something to send, and sending one frame after another.
`timescale 1ns/1ps
module bench;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    integer i, k, seed = 7, symbols = 0;
    wire tx_valid;
    always #10 clk = ~clk;
    `TOP dut (.clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(), .tx_valid(tx_valid),
              .tx_c1(), .tx_c2(), .tx_busy(), .seu_detected(), .mbu_detected());
    always @(posedge clk) if (tx_valid === 1'b1) symbols = symbols + 1;

    task send(input [7:0] b);
        for (k = 7; k >= 0; k = k - 1) begin
            spi_mosi = b[k]; repeat (6) @(posedge clk); #1 spi_sck = 1; repeat (6) @(posedge clk); #1 spi_sck = 0;
        end
    endtask
    task frame(input integer n);
        begin
            spi_cs_n = 0; repeat (6) @(posedge clk); #1 send(8'h01);
            for (i = 0; i < n; i = i + 1) send($random(seed));
            repeat (6) @(posedge clk); #1 spi_cs_n = 1; repeat (12) @(posedge clk); #1;
        end
    endtask

    initial begin
        repeat (12) @(posedge clk); #1 rst_n = 1; repeat (10) @(posedge clk); #1 tx_en = 1;
        if ($test$plusargs("send")) begin
            frame(12); symbols = 0;
            $dumpfile("send.vcd"); $dumpvars(0, dut); frame(14); frame(9); frame(14);
        end else begin
            $dumpfile("wait.vcd"); $dumpvars(0, dut); repeat (2000) @(posedge clk);
        end
        $display("%0d symbols", symbols); $finish;
    end
endmodule
