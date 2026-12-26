`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.4 - Cosimulation against v5.3 with random programs. The two chips get the same transactions, each one with its own codes, and have to
// send the same symbols and give the same answers. v5.4 has two more registers in the way, so each symbol comes out a few cycles later.
// The programs are the ones that both chips treat alike: frames are opened before sending bytes, closed once, and no byte arrives with the memory full.
// The flag of a frame that was cut is not compared: whether a byte arrives in time may depend on those few cycles.
module tb_cosim_v54;
    reg clk = 0, rst_n = 0, tx_en = 0, cs_n = 1, sck = 0, mosi3 = 0, mosi4 = 0;
    always #10 clk = ~clk;
    wire miso3, v3, a3, b3, busy3, seu3, mbu3, miso4, v4, a4, b4, busy4, seu4, mbu4;
    radlink_soc_v53_top #(.CHIP_ID(8'h77)) u53 (.clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(cs_n), .spi_sck(sck), .spi_mosi(mosi3), .spi_miso(miso3),
        .tx_valid(v3), .tx_c1(a3), .tx_c2(b3), .tx_busy(busy3), .seu_detected(seu3), .mbu_detected(mbu3));
    radlink_soc_v54_top #(.CHIP_ID(8'h77)) u54 (.clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(cs_n), .spi_sck(sck), .spi_mosi(mosi4), .spi_miso(miso4),
        .tx_valid(v4), .tx_c1(a4), .tx_c2(b4), .tx_busy(busy4), .seu_detected(seu4), .mbu_detected(mbu4));

    localparam integer LEN = 1 << 16;
    reg [1:0] s3 [0:LEN-1], s4 [0:LEN-1];
    integer   t3 [0:LEN-1];
    integer n3 = 0, n4 = 0, cyc = 0, dif = 0, answers = 0, total = 0, least = 1000, most = -1000, late, resets = 0;
    integer seed = 1, nops = 1500, op, k, i, n, half = 7, open = 0;
    reg [7:0] c, d, r3, r4, mask;

    always @(posedge clk) begin
        cyc = cyc + 1;
        if (v3) begin s3[n3] = {a3, b3}; t3[n3] = cyc; n3 = n3 + 1; end
        if (v4) begin
            s4[n4] = {a4, b4}; total = total + 1;
            if (n4 >= n3 || s4[n4] !== s3[n4]) begin dif = dif + 1; if (dif < 10) $display("symbol %0d is different, at cycle %0d", n4, cyc); end
            else begin late = cyc - t3[n4]; if (late < least) least = late; if (late > most) most = late; end
            n4 = n4 + 1;
        end
    end

    function integer rnd(input integer m); rnd = $unsigned($random(seed)) % m; endfunction
    task w(input integer m); begin repeat (m) @(posedge clk); #(1 + rnd(18)); end endtask
    task both(input [7:0] x3, input [7:0] x4);
        integer j;
        for (j = 7; j >= 0; j = j - 1) begin mosi3 = x3[j]; mosi4 = x4[j]; w(half); sck = 1; r3[j] = miso3; r4[j] = miso4; w(half); sck = 0; end
    endtask
    task command(input [6:0] x); both({1'b0, x}, {^x, x}); endtask
    task open_cs; begin cs_n = 0; w(5); end endtask
    task close_cs; begin w(5); cs_n = 1; w(6); end endtask
    task read(input [6:0] x, input [7:0] m);
        begin
            open_cs; command(x); both(8'h00, 8'h00); close_cs; answers = answers + 1;
            if ((r3 ^ r4) & m) begin dif = dif + 1; if (dif < 10) $display("command %h answers %h in v5.3 and %h in v5.4", x, r3, r4); end
        end
    endtask
    task empty; begin tx_en = 1; while (busy3 || busy4) @(posedge clk); w(20); if (n3 != n4) begin dif = dif + 1; $display("%0d and %0d symbols", n3, n4); end n3 = 0; n4 = 0; end endtask

    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("n=%d", nops)) nops = 1500;
        repeat (10) @(posedge clk); #3 rst_n = 1; w(12);
        for (op = 0; op < nops; op = op + 1) begin
            half = 7 + rnd(4); k = rnd(100);
            if (n3 > LEN - 6000) empty;
            if (k < 8) begin tx_en = ~tx_en; w(3 + rnd(60)); end
            else if (k < 10) begin                                              // in the middle of anything; what was sent until here has been compared
                rst_n = 0; w(9 + rnd(5)); n3 = 0; n4 = 0; rst_n = 1; w(12); open = 0; resets = resets + 1;
            end
            else if (k < 13) w(rnd(3000));
            else if (k < 50) begin                                              // a frame, or more of it
                n = rnd(9);
                if (!tx_en && u53.u_lane_a.count + n + 3 > 16) tx_en = 1;
                while (u53.u_lane_a.count + n + 3 > 16) @(posedge clk);
                #3; open_cs; command(open ? 7'h02 : 7'h01); open = 1;
                for (i = 0; i < n; i = i + 1) begin d = $random(seed); both(d, d); end
                if (rnd(12) == 0) begin for (i = 0; i < 3; i = i + 1) begin mosi3 = rnd(2); mosi4 = mosi3; w(half); sck = 1; w(half); sck = 0; end end   // cut in the middle of a byte
                close_cs;
            end
            else if (k < 65) begin
                if (open) begin
                    if (!tx_en && u53.u_lane_a.count > 13) tx_en = 1;
                    while (u53.u_lane_a.count > 13) @(posedge clk);
                    #3; open_cs; command(7'h0A); close_cs; open = 0;
                end
            end
            else if (k < 70) begin open_cs; command(7'h0F); d = rnd(3) ? rnd(16) : 16 + rnd(48); both(d, d); close_cs; end
            else if (k < 72) begin open_cs; command(7'h0D); close_cs; end       // the self-test of the lanes
            else if (k < 74) begin open_cs; command(7'h05); close_cs; end
            else if (k < 76) begin open_cs; command(7'h12 + rnd(100)); both(8'hA5, 8'hA5); close_cs; end     // it does not exist
            else case (rnd(9))
                0: read(7'h04, 8'hFF); 1: read(7'h06, 8'hFF); 2: read(7'h07, 8'hFF); 3: read(7'h08, 8'hFF); 4: read(7'h09, 8'hFF);
                5: read(7'h0B, 8'hFF); 6: read(7'h0E, 8'hBF); 7: read(7'h10, 8'hFF);
                default: begin while (busy3 != busy4) @(posedge clk); if (!busy3) read(7'h03, 8'hFF); end
            endcase
        end
        empty;
        $display("%0d transactions, %0d resets, %0d symbols and %0d answers compared; each symbol comes out %0d to %0d cycles later: %0d differences -> %0s",
                 nops, resets, total, answers, least, most, dif, (dif != 0 || total == 0) ? "FAIL" : "PASS");
        $finish;
    end
endmodule
`default_nettype wire
