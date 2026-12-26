`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.4 - Injection campaign.
//
// 1. One hit in every flip-flop of the chip, one at a time: with the frame waiting in the FIFO (phase 0), and at a random
//    cycle while a frame goes in by SPI and out by TX (phase 1).
// 2. The clock of each of the 20 parts, one part at a time, while a frame goes in and out: an extra edge, a
//    missing one, a clock that stops low or high, and a clock that jumps at random during the whole frame (phase 2).
// In every case: (a) the symbols are the ones of the reference, (b) 45 cycles later the lanes agree again, and for
// the hits, (c) the SEU counter goes up by 1 and only 1 (0 or 1 in the samplers, and in memory that is empty or being replaced).
module tb_seu_v54;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;
    always #10 clk = ~clk;

    radlink_soc_v54_top dut (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso), .tx_valid(tx_valid), .tx_c1(tx_c1),
        .tx_c2(tx_c2), .tx_busy(tx_busy), .seu_detected(seu_detected), .mbu_detected(mbu_detected)
    );
`include "sim/ccsds_ref.vh"
`include "sim/spi_host_v54.vh"
`include "sim/seu_sites_v54.vh"

    integer sym = 0, bad = 0, seed = 53, k, i, phase, reps, rep, kind;
    integer f_out = 0, f_heal = 0, f_cnt = 0, f_mbu = 0, runs = 0, cruns = 0;
    reg [7:0] c0, c1;
    reg       armed = 0, wild = 0;
    integer   cd = 0;
    wire      apart = |dut.dis;

    always @(posedge clk) if (tx_valid === 1'b1) begin
        if (sym >= exp_n || tx_c1 !== exp_c1[sym] || tx_c2 !== exp_c2[sym]) bad = bad + 1;
        sym = sym + 1;
    end
    // A hit falls in the middle of a cycle, far from the edge
    always @(negedge clk) if (armed) begin
        if (cd == 0) begin flip(k); armed = 0; end
        else cd = cd - 1;
    end
    // The clock that jumps at random, never at the same instant as an edge of the good one
    always begin
        #(1 + $unsigned($random(seed)) % 17);
        if (wild) begin if ($time % 10 == 0) #1; bad_ck = ~bad_ck; end
    end

    task reset_all;
        begin
            rst_n = 0; tx_en = 0; spi_cs_n = 1; spi_sck = 0;
            repeat (8) @(posedge clk); #1 rst_n = 1; repeat (8) @(posedge clk); #1;
            ref_reset; sym = 0; bad = 0;
        end
    endtask
    task new_frame;
        begin
            for (i = 0; i < 5; i = i + 1) fr[i] = $random(seed);
            ref_frame(5);
            c0 = dut.u_lane_a.seu_count;
        end
    endtask
    task finish_frame;
        begin
            while (tx_busy || armed) @(posedge clk);
            repeat (80) @(posedge clk); #1;             // a whole round of the scrubber
            tx_en = 0;
            c1 = dut.u_lane_a.seu_count - c0;
        end
    endtask
    task judge(input clock);
        begin
            if (apart !== 1'b0) begin f_heal = f_heal + 1; $display("DOES NOT HEAL site %0d phase %0d kind %0d", k, phase, kind); end
            if (mbu_detected !== 1'b0) f_mbu = f_mbu + 1;
            if (bad != 0 || sym != exp_n) begin
                f_out = f_out + 1; $display("WRONG OUTPUT site %0d phase %0d kind %0d", k, phase, kind); reset_all;
            end
            if (!clock && (c1 > 1 || (site_kind(k) == 0 && c1 != 1))) begin
                f_cnt = f_cnt + 1; $display("COUNT %0d site %0d kind %0d phase %0d", c1, k, site_kind(k), phase);
            end
            if ((f_out + f_heal + f_cnt + f_mbu) != 0 && $test$plusargs("corta")) begin $display("-> FAIL"); $finish; end
            if (dut.u_lane_a.seu_count > 100) begin spi_cmd(CLEAR); repeat (4) @(posedge clk); #1; end
            if (exp_n > REF_MAX - 2000) begin ref_reset; sym = 0; reset_all; end
        end
    endtask

    initial begin
        if (!$value$plusargs("reps=%d", reps)) reps = 1;
        spi_half = 5; kind = 0;
        reset_all;
        for (rep = 0; rep < reps; rep = rep + 1)
        for (phase = 0; phase < 2; phase = phase + 1)
            for (k = 0; k < N_SITES; k = k + 1) begin
                new_frame;
                if (phase == 0) begin
                    spi_frame(5); spi_cmd(CLOSE);
                    armed = 1; cd = 2; repeat (45) @(posedge clk); #1;
                    if (apart !== 1'b0) begin f_heal = f_heal + 1; $display("DOES NOT HEAL site %0d", k); end
                    tx_en = 1;
                end else begin
                    tx_en = 1; armed = 1; cd = 5 + $unsigned($random(seed)) % 700;
                    spi_frame(5); spi_cmd(CLOSE);
                end
                finish_frame; runs = runs + 1; judge(0);
            end
        phase = 2;
        for (rep = 0; rep < 4 * reps; rep = rep + 1)
            for (k = 0; k < N_PARTS; k = k + 1)
                for (kind = 0; kind < 5; kind = kind + 1) begin
                    new_frame;
                    tx_en = 1;
                    fork
                        begin spi_frame(5); spi_cmd(CLOSE); end
                        begin
                            if (kind < 3) repeat (5 + $unsigned($random(seed)) % 700) @(posedge clk);
                            case (kind)
                                0: begin                                    // one more edge, somewhere in the low half
                                    @(negedge clk); #1 bad_ck = 0; take_clock(k); #($unsigned($random(seed)) % 4 + 1) bad_ck = 1; #3 bad_ck = 0; #1 give_clock(k);
                                end
                                1: begin                                    // one edge less
                                    @(negedge clk); #1 bad_ck = 0; take_clock(k); @(negedge clk); #1 give_clock(k);
                                end
                                2: begin                                    // stops low, then high
                                    @(negedge clk); #1 bad_ck = 0; take_clock(k); repeat (150) @(posedge clk); #3 bad_ck = 1;
                                    repeat (150) @(posedge clk); #3 give_clock(k);
                                end
                                3: begin                                    // stopped during the whole frame
                                    #1 bad_ck = rep[0]; take_clock(k);
                                end
                                default: begin bad_ck = clk; take_clock(k); wild = 1; end
                            endcase
                        end
                    join
                    while (tx_busy) @(posedge clk);
                    repeat (4) @(posedge clk); @(negedge clk); #1 wild = 0;
                    if (bad_ck) #1 bad_ck = 0;
                    #1 give_clock(k);
                    finish_frame; cruns = cruns + 1; judge(1);
                end
        $display("%0d hits in %0d flip-flops, %0d clock faults in %0d parts: wrong output %0d | not healed %0d | wrong count %0d | false MBU %0d -> %0s",
                 runs, N_SITES, cruns, N_PARTS, f_out, f_heal, f_cnt, f_mbu, (f_out + f_heal + f_cnt + f_mbu) ? "FAIL" : "PASS");
        $finish;
    end
endmodule
`default_nettype wire
