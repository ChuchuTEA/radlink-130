// Two uses of the chip, to know how much power it takes: waiting for something to send, and sending one frame after another without a gap.
`timescale 1ns/1ps
`ifndef START                    // the command that begins a frame: 8'h81 in v5.4
`define START 8'h01
`endif
module bench;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    integer i, k, seed = 7, pairs = 0, gap = 0, since = 0;
    reg on = 0;
    wire tx_valid;
    always #10 clk = ~clk;
    `TOP dut (.clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(), .tx_valid(tx_valid),
              .tx_c1(), .tx_c2(), .tx_busy(), .seu_detected(), .mbu_detected());
    always @(posedge clk) if (on) begin
        since = since + 1;
        if (tx_valid === 1'b1) begin
            if (pairs > 0 && since > gap) gap = since;
            pairs = pairs + 1; since = 0;
        end
    end

    task send(input [7:0] b);
        for (k = 7; k >= 0; k = k - 1) begin
            spi_mosi = b[k]; repeat (6) @(posedge clk); #1 spi_sck = 1; repeat (6) @(posedge clk); #1 spi_sck = 0;
        end
    endtask
    task open;  begin spi_cs_n = 0; repeat (6) @(posedge clk); #1; end endtask
    task close; begin repeat (6) @(posedge clk); #1 spi_cs_n = 1; repeat (12) @(posedge clk); #1; end endtask
    task frame(input integer n);
        begin
            open; send(`START); for (i = 0; i < n; i = i + 1) send($random(seed)); close;
            open; send(8'h0A); close;                   // CRC and end of the frame
        end
    endtask

    initial begin
        repeat (12) @(posedge clk); #1 rst_n = 1; repeat (10) @(posedge clk); #1 tx_en = 1;
        if ($test$plusargs("send")) begin
            open; send(8'h0F); send(8'd12); close;      // a pair of symbols every 13 cycles: a bit slower than the SPI, so there is always something to send
            frame(12);
            $dumpfile("send.vcd"); $dumpvars(0, dut); on = 1; frame(12); frame(12); frame(12); on = 0;
        end else begin
            $dumpfile("wait.vcd"); $dumpvars(0, dut); on = 1; repeat (2000) @(posedge clk); on = 0;
        end
        $display("%0d pairs of symbols, the longest gap %0d cycles", pairs, gap); $finish;
    end
endmodule
