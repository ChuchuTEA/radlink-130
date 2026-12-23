// The three computers are silent, so each lane has to answer with its own copy of the last vote. One bit of one copy is flipped, once. Each vote
// takes 8 192 cycles
`timescale 1ns/1ps
module tb;
    reg clk = 0, rst_n = 0;
    wire [7:0] y0, y1;
    integer n = 0;
    always #5 clk = ~clk;
    always @(posedge clk) if (rst_n) n <= n + 1;
    tt_um_tmr_voter good (.ui_in(8'd0), .uo_out(y0), .uio_in(8'd0), .uio_out(), .uio_oe(), .ena(1'b1), .clk(clk), .rst_n(rst_n));
    tt_um_tmr_voter hit  (.ui_in(8'd0), .uo_out(y1), .uio_in(8'd0), .uio_out(), .uio_oe(), .ena(1'b1), .clk(clk), .rst_n(rst_n));
    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        wait (n == 9000);
        @(negedge clk);
`ifdef GATES
        hit.`FF.IQ = ~hit.`FF.IQ;
`else
        hit.spi1.previous_voted_r[3] = ~hit.spi1.previous_voted_r[3];
`endif
        wait (n == 34000);
        $display("%0s: three votes later the output is %b, and it should be %b", y1 === y0 ? "harmless" : "HARM", y1, y0);
        $finish(0);
    end
endmodule
