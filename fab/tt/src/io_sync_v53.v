`default_nettype none

// RadLink-130 v5.3 - Input pins: three samplers outside the lanes, and the filter inside each lane
//
// Up to v5.2 each lane sampled the pins for itself. A pin that changes right at the clock edge can be seen old by one
// lane and new by another. With three good lanes the vote settles it. With one lane lost, the vote is the word of the
// lost one, and if that word is moving, the two good lanes may read it differently and part ways.
// Three parties cannot agree when one of them says different things to the others: a fourth is needed. Here the
// ones that sample and the ones that vote are different parts of the chip, each with its own clock. If a lane is lost,
// the three samples are good and still, so the other two lanes read the same. If a sampler is lost, the three lanes
// may store different values, but the three are good and the next vote settles it. No extra registers, no extra delay.
//
// The same trick serves the flag that says "this lane differs from the vote": a lost lane gives it to a sampler, which
// hands the same value to everybody.
(* keep_hierarchy *)
module sampler_v53 #(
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
    always @(posedge ck) begin
        s1    <= pins;
        dis_q <= dis;
    end
endmodule

// Each signal changes only if it repeats in 2 of the last 3 samples: a pulse on a pin that lasts one sample does
// nothing, or at most moves by one cycle an edge that was right next to it. Same delay as in v5.2.
module io_filter_v53 (
    input  wire        clk,
    input  wire [4:0]  v_s1,            // voted sample of the pins
    input  wire [14:0] v_hist,          // the last three, voted
    output wire [15:0] st_out,
    output wire        tx_en_s,
    output wire        cs_high,
    output wire        sck_s,
    output wire        mosi_s
);
    reg [4:0] h1, h2, h3;
    reg       rst_q;
    assign st_out = {rst_q, h3, h2, h1};

    wire [4:0] v1 = v_hist[4:0], v2 = v_hist[9:5], v3 = v_hist[14:10];
    wire [4:0] f  = (v1 & v2) | (v2 & v3) | (v1 & v3);

    always @(posedge clk) begin
        h1    <= v_s1;
        h2    <= v1;
        h3    <= v2;
        rst_q <= f[4];
    end

    assign {tx_en_s, cs_high, sck_s, mosi_s} = f[3:0];
endmodule

`default_nettype wire
