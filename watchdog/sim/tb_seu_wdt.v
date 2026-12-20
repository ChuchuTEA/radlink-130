`timescale 1ns/1ps
// Flips each of the 153 registers, many times and at random moments. The outputs have to stay equal, cycle by cycle, to
// those of a watchdog with a single lane that nobody touches
module tb_seu_wdt;
    reg clk = 0, rst_n = 0, en = 1, win = 0, kick = 0; reg [1:0] tsel = 0; always #5 clk = ~clk;
    wire [3:0] y, z;
    wdt_top #(.TMR(1)) dut (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(y[3]), .pwr_cut(y[2]), .warn(y[1]), .seu(y[0]));
    wdt_top #(.TMR(0)) ref_ (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(z[3]), .pwr_cut(z[2]), .warn(z[1]), .seu(z[0]));
    integer i, b, l, v, semilla = 7, errores = 0, golpes = 0, contados = 0, reinicios = 0, veces; reg comparar = 0, r = 1;
    always @(negedge clk) if (comparar) begin if (y[3:1] !== z[3:1]) errores = errores + 1; if (r && !y[3]) reinicios = reinicios + 1; r = y[3]; contados = contados + y[0]; end
`define GOLPE(R) begin {R.s1, R.s2, R.seu, R.h1, R.h2, R.rst_q, R.kick_q, R.pre, R.tmr, R.st, R.fails, R.pads, R.ts} = \
        {R.s1, R.s2, R.seu, R.h1, R.h2, R.rst_q, R.kick_q, R.pre, R.tmr, R.st, R.fails, R.pads, R.ts} ^ (51'd1 << b); end
    always begin repeat (1 + $unsigned($random(semilla)) % 700) @(negedge clk); kick = 1; repeat (4) @(negedge clk); kick = 0; end
    always begin repeat (3000) @(negedge clk); win = $random(semilla); tsel[0] = $random(semilla); end
    initial begin
        if (!$value$plusargs("veces=%d", veces)) veces = 40;
        repeat (12) @(negedge clk); rst_n = 1; repeat (8) @(negedge clk); comparar = 1;
        for (v = 0; v < veces; v = v + 1) for (l = 0; l < 3; l = l + 1) for (b = 0; b < 51; b = b + 1) begin
            repeat (5 + $unsigned($random(semilla)) % 60) @(negedge clk); #1;
            case (l) 0: `GOLPE(dut.u_lane_a) 1: `GOLPE(dut.gen_tmr.u_lane_b) default: `GOLPE(dut.gen_tmr.u_lane_c) endcase
            golpes = golpes + 1;
        end
        repeat (20) @(negedge clk);
        $display("flips=%0d errors=%0d reported=%0d of %0d resets=%0d", golpes, errores, contados, golpes / 51 * 38, reinicios);
        $display("%0s", (errores == 0 && contados == golpes / 51 * 38 && reinicios > 50) ? "PASS" : "FAIL"); $finish;
    end
endmodule
