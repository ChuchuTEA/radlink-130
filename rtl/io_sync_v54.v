`default_nettype none

// RadLink-130 v5.4 - Input pins: three samplers outside the lanes, and the filter inside each lane
//
// Why the samplers are parts of their own is told in io_sync_v53.v. New in v5.4:
//  - A second register in each sampler. A flip-flop that reads a pin right when it changes may stay a while between 0 and 1.
//    Slow transistors, in the cold and with little voltage, take longer than what was left of the cycle after the vote of
//    the lanes. Now the first register has a whole cycle to settle before anybody uses it, and what was left is on top of that.
//  - A sampler that stays quiet is noticed. A lost sampler that says always the same did no harm, and nobody knew.
(* keep_hierarchy *)
module sampler_v54 #(
    parameter integer W = 5
) (
    input  wire         clk,
    input  wire [W-1:0] pins,           // RadLink-130: {rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi}
    input  wire         dis,            // one lane differs from the vote
    output reg  [W-1:0] s1,
    output reg          dis_q
);
    wire ck;
    clk_root_v53 u_ck (.a(clk), .y(ck));

    // No reset: the reset comes from here
    reg [W-1:0] s0;
    reg         dis_0;
    always @(posedge ck) begin
        s0    <= pins;
        s1    <= s0;
        dis_0 <= dis;
        dis_q <= dis_0;
    end
endmodule

// Each signal changes only if it repeats in 2 of the last 3 samples: a pulse on a pin that lasts one sample does
// nothing, or at most moves by one cycle an edge that was right next to it. One cycle later than in v5.3.
//
// `odd` says that a sampler has been contradicting the other two for three cycles in a row, about pins that were not
// changing. When a pin changes right at the clock edge a good sampler may see it one cycle before the others, and only one:
// three in a row would take three pins that change in three consecutive cycles, all of them right at the edge.
module io_filter_v54 (
    input  wire        clk,
    input  wire [4:0]  s1_a,            // the pins, as each sampler saw them
    input  wire [4:0]  s1_b,
    input  wire [4:0]  s1_c,
    input  wire [17:0] v_st,            // voted state: {odd2, odd1, rst_q, h3, h2, h1}
    output wire [17:0] st_out,
    output wire        rst_n,
    output wire        tx_en_s,
    output wire        cs_high,
    output wire        sck_s,
    output wire        mosi_s,
    output wire        odd
);
    wire [4:0] v_s1;
    tmr_maj_v51 #(.WIDTH(5)) u_pin_vote (.a(s1_a), .b(s1_b), .c(s1_c), .y(v_s1));

    reg [4:0] h1, h2, h3;
    reg       rst_q, odd1, odd2;
    assign st_out = {odd2, odd1, rst_q, h3, h2, h1};

    wire [4:0] v1 = v_st[4:0], v2 = v_st[9:5], v3 = v_st[14:10];
    wire [4:0] f  = (v1 & v2) | (v2 & v3) | (v1 & v3);
    wire       v_odd1 = v_st[16], v_odd2 = v_st[17];

    // One sampler says something else about a pin whose vote is the same as in the last cycle
    wire now_odd = |(((s1_a ^ v_s1) | (s1_b ^ v_s1) | (s1_c ^ v_s1)) & ~(v_s1 ^ v1));

    always @(posedge clk) begin
        h1    <= v_s1;
        h2    <= v1;
        h3    <= v2;
        rst_q <= f[4];
        odd1  <= now_odd;
        odd2  <= v_odd1 && now_odd;
    end

    assign rst_n = v_st[15];
    assign {tx_en_s, cs_high, sck_s, mosi_s} = f[3:0];
    assign odd = v_odd2 && now_odd;
endmodule

`default_nettype wire
