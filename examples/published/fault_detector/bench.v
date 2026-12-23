// One flip-flop of the reset synchroniser is flipped, once, while the chip talks to its sensor
`timescale 1ns/1ps
module tb;
    reg clk = 0, rst_n = 0, miso = 0, drdy = 0;
    wire [3:0] y0, y1;
    integer n = 0, bad = 0, first = 0, busy = 0;
    reg [15:0] r = 16'hACE1;
    always #31 clk = ~clk;
    `define CHIP(NAME, Y) top NAME (.clk(clk), .sys_rst_n(rst_n), .c_miso(miso), .sensor_drdy(drdy), .tmr_forward_en(1'b0), .cmd_sclk(1'b1), .cmd_csn(1'b1), \
        .cmd_mosi(1'b0), .c_csn_IN(1'b0), .c_sclk_IN(1'b0), .c_mosi_IN(1'b0), .fault_flag_out_IN(1'b0), \
        .c_csn_OUT(Y[3]), .c_sclk_OUT(Y[2]), .c_mosi_OUT(Y[1]), .fault_flag_out_OUT(Y[0]))
    `CHIP(good, y0);
    `CHIP(hit, y1);
    always @(posedge clk) n <= n + 1;
    always @(negedge clk) begin
        r = {r[14:0], r[15] ^ r[13] ^ r[12] ^ r[10]};
        miso = r[0];
        if (n % 600 == 599) drdy = ~drdy;
        if (n > 20 && !y0[3]) busy = busy + 1;
        if (n > 20 && y1 !== y0) begin
            if (bad == 0) first = n;
            bad = bad + 1;
        end
    end
    initial begin
        repeat (10) @(negedge clk);
        rst_n = 1;
        wait (n == 2000);
        @(negedge clk) #1;
`ifdef GATES
        hit.`FF.IQ = ~hit.`FF.IQ;
`else
        hit.rst_s_b[1] = ~hit.rst_s_b[1];
`endif
        wait (n == 4000);
        if (busy == 0) $display("ERROR: the good chip never talked to its sensor");
        if (bad) $display("HARM: %0d cycles later the pins of the chip are wrong, and they are wrong in %0d of the next 2000", first - 2000, bad);
        else     $display("harmless: no pin changes in the next 2000 cycles");
        $finish(0);
    end
endmodule
