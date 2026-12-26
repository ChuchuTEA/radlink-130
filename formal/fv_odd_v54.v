`default_nettype none
// RadLink-130 v5.4 - The alarm of the samplers, with no limit of cycles.
//
// A pin may change right at the clock edge. Then a sampler reads the new value or the old one, and the new one in the next cycle. If the host goes in step
// with this clock it may be always the same sampler, and several pins may change one after another.
//  1. The alarm never rises for that: whatever the pins do and whoever is late, as long as each level lasts two cycles.
//  2. A sampler that stays quiet is noticed: if it holds a wrong value while no pin changes for four samples, the alarm rises.
module fv_odd_v54 (
    input wire       clk,
    input wire [4:0] pins,                          // at this clock edge
    input wire [4:0] late_a, late_b, late_c         // the pins that each sampler still sees as they were at the last one
);
    (* anyconst *) reg       dead;                  // sampler A is lost, and it always says the same
    (* anyconst *) reg [4:0] stuck;
    reg [4:0] p1, p2, p3;
    reg [2:0] n = 3'd0;
    always @(posedge clk) begin
        p1 <= pins; p2 <= p1; p3 <= p2;
        if (n != 3'd7) n <= n + 3'd1;
    end
    always @* if (n > 3'd1) assume (((pins ^ p1) & (p1 ^ p2)) == 5'd0);

    wire [4:0]  s_a = dead ? stuck : (pins ^ (late_a & (pins ^ p1)));
    wire [4:0]  s_b = pins ^ (late_b & (pins ^ p1));
    wire [4:0]  s_c = pins ^ (late_c & (pins ^ p1));
    wire [16:0] st;
    wire        rst_n, tx_en, cs_high, sck, mosi, odd;
    io_filter_v54 u (.clk(clk), .s1_a(s_a), .s1_b(s_b), .s1_c(s_c), .v_st(st), .st_out(st), .rst_n(rst_n), .tx_en_s(tx_en), .cs_high(cs_high), .sck_s(sck), .mosi_s(mosi), .odd(odd));

    always @(posedge clk) begin
        if (n > 3'd3 && !dead) assert (!odd);
        if (n > 3'd4 && dead && pins == p1 && p1 == p2 && p2 == p3 && stuck != pins) assert (odd);
        cover (n > 3'd4 && !dead && $past(s_a != s_b) && $past(s_a != s_b, 2) && $past(s_a != s_b, 3) && s_a != s_b);      // four cycles in a row with a sampler that disagrees
        cover (n > 3'd4 && dead && odd);
    end
endmodule
`default_nettype wire
