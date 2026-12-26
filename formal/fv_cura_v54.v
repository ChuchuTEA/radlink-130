`default_nettype none
// RadLink-130 v5.4 - The whole chip heals itself, with no limit of cycles.
//
// Theorem: whatever the state of each lane (any three states, even impossible ones), one cycle later the three are equal in all of their
// 282 registers. The samplers may disagree between them, and so may their flags: the three lanes read the same samplers, so they
// agree anyway. In v5.2 the 10 registers that sampled the pins inside each lane were an exception; now there is none.
// The self-test of the vote stays off, because its job is to push a lane aside.
module fv_cura_v54 (
    input wire        clk,
    input wire [4:0]  s1_a, s1_b, s1_c,
    input wire [2:0]  dis_q,
    input wire [13:0] rd, sc,
    input wire [2:0]  tx
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    wire [281:0] st [0:2];
    wire [2:0]   dis;
    wire [12:0]  q  [0:2];
    wire [13:0]  we [0:2], d [0:2];
    wire [6:0]   o  [0:2];
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        radlink_lane_v54 u (.clk(clk), .bist_here(1'b0), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c), .st_a(st[0]), .st_b(st[1]), .st_c(st[2]),
            .st_out(st[g]), .dis_out(dis[g]), .dis_q(dis_q), .rd_code(rd), .sc_code(sc), .mem_q(q[g]), .mem_we(we[g]), .mem_d(d[g]),
            .tx_pins(tx), .pad_out(o[g]));
    end endgenerate
    always @(posedge clk) if (past) begin
        assert (st[0] == st[1] && st[1] == st[2]);
        assert (q[0] == q[1] && q[1] == q[2] && we[0] == we[1] && we[1] == we[2] && d[0] == d[1] && d[1] == d[2] && o[0] == o[1] && o[1] == o[2]);
        assert (dis == 3'b000);
        cover ($past(st[0] != st[1] && st[1] != st[2]) && s1_a != s1_b && dis_q == 3'b101);
    end
endmodule
`default_nettype wire
