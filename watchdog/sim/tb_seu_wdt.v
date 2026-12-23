`timescale 1ns/1ps
// Flips each of the 156 registers, many times and at random moments, and then attacks the clock of each of the six parts: it stops, or it
// jumps at random. The outputs have to stay equal, cycle by cycle, to those of a watchdog with a single lane that nobody touches
module tb_seu_wdt;
    reg clk = 0, rst_n = 0, en = 1, win = 0, kick = 0; reg [1:0] tsel = 0; always #5 clk = ~clk;
    wire [3:0] y, z;
    wdt_top #(.TMR(1)) dut (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(y[3]), .pwr_cut(y[2]), .warn(y[1]), .seu(y[0]));
    wdt_top #(.TMR(0)) ref_ (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(z[3]), .pwr_cut(z[2]), .warn(z[1]), .seu(z[0]));
    integer b, l, v, seed = 7, errors = 0, flips = 0, seen = 0, resets = 0, times, bad_ck = 0; reg compare = 0, r = 1, ck = 0, wild = 0;
    always @(negedge clk) if (compare) begin if (y[3:1] !== z[3:1]) errors = errors + 1; if (r && !y[3]) resets = resets + 1; r = y[3]; seen = seen + y[0]; end
`define FLIP(R) {R.seu, R.h1, R.h2, R.h3, R.rst_q, R.kick_q, R.pre, R.tmr, R.st, R.fails, R.pads, R.ts} = \
        {R.seu, R.h1, R.h2, R.h3, R.rst_q, R.kick_q, R.pre, R.tmr, R.st, R.fails, R.pads, R.ts} ^ (45'd1 << b)
`define FLIPS(R) {R.s1, R.dis_q} = {R.s1, R.dis_q} ^ (7'd1 << (b - 45))
    always begin repeat (1 + $unsigned($random(seed)) % 700) @(negedge clk); kick = 1; repeat (4) @(negedge clk); kick = 0; end
    always begin repeat (3000) @(negedge clk); win = $random(seed); tsel[0] = $random(seed); end
    always begin #(1 + $unsigned($random(seed)) % 8); if (wild && $time % 5 != 0) ck = ~ck; end        // never together with the good clock
    initial begin
        if (!$value$plusargs("times=%d", times)) times = 40;
        repeat (12) @(negedge clk); rst_n = 1; repeat (8) @(negedge clk); compare = 1;
        for (v = 0; v < times; v = v + 1) for (l = 0; l < 3; l = l + 1) for (b = 0; b < 52; b = b + 1) begin
            repeat (5 + $unsigned($random(seed)) % 60) @(negedge clk); #1;
            if (b < 45) case (l) 0: `FLIP(dut.u_lane_a); 1: `FLIP(dut.gen_tmr.u_lane_b); default: `FLIP(dut.gen_tmr.u_lane_c); endcase
            else        case (l) 0: `FLIPS(dut.u_smp_a); 1: `FLIPS(dut.gen_tmr.u_smp_b); default: `FLIPS(dut.gen_tmr.u_smp_c); endcase
            flips = flips + 1;
        end
        repeat (20) @(negedge clk);
        $display("flips=%0d errors=%0d reported=%0d of %0d resets=%0d", flips, errors, seen, flips / 52 * 45, resets);
        r = (errors == 0 && seen == flips / 52 * 45 && resets > 50);
        for (v = 0; v < times; v = v + 1) for (l = 0; l < 6; l = l + 1) for (b = 0; b < 3; b = b + 1) begin
            @(negedge clk); #1 ck = (b == 1); wild = (b == 2);
            case (l) 0: force dut.u_lane_a.u_ck.y = ck; 1: force dut.gen_tmr.u_lane_b.u_ck.y = ck; 2: force dut.gen_tmr.u_lane_c.u_ck.y = ck;
                     3: force dut.u_smp_a.u_ck.y = ck;  4: force dut.gen_tmr.u_smp_b.u_ck.y = ck;  default: force dut.gen_tmr.u_smp_c.u_ck.y = ck; endcase
            repeat (300 + $unsigned($random(seed)) % 900) @(negedge clk); #1 wild = 0; #1 ck = 0; #1;
            case (l) 0: release dut.u_lane_a.u_ck.y; 1: release dut.gen_tmr.u_lane_b.u_ck.y; 2: release dut.gen_tmr.u_lane_c.u_ck.y;
                     3: release dut.u_smp_a.u_ck.y;  4: release dut.gen_tmr.u_smp_b.u_ck.y;  default: release dut.gen_tmr.u_smp_c.u_ck.y; endcase
            bad_ck = bad_ck + 1; repeat (6) @(negedge clk); if (dut.dis !== 3'b000) errors = errors + 1;
        end
        $display("clock faults=%0d errors=%0d", bad_ck, errors);
        $display("%0s", (r && errors == 0) ? "PASS" : "FAIL"); $finish;
    end
endmodule
