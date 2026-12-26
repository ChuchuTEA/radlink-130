`default_nettype none
// RadLink-130 v5.4 - Power on with one part already lost.
//
// fv_parts_v54 starts from good lanes that are equal to each other and to the healthy chip, "after a reset they are". This proves it.
// Nothing is supposed here: every register and the whole memory start with any value, one part (a lane, a sampler or a memory column) is
// dead from the first moment and tells each reader a different thing, and rst_n stays low for 8 cycles. From the last cycle of the reset to
// the third one after it, the good lanes hold the values of the reset, and they are equal.
// It is bounded because the fact is bounded: from any state, in cycles 8 to 12.
module fv_start_v54 (input wire clk, input wire [4:0] pin_a, pin_b, pin_c);
    (* anyconst *) wire [4:0] lost;             // 0-2: that lane; 3-5: that sampler; 6-19: that column of the memory
    localparam N = 282;
    (* anyseq *) wire [3*N-1:0] x_st; (* anyseq *) wire [14:0] x_s; (* anyseq *) wire [2:0] x_dq, x_dis; (* anyseq *) wire [6:0] x_pad;
    (* anyseq *) wire [209:0] x_q; (* anyseq *) wire [41:0] x_rd, x_sc;
    wire [N-1:0] st [0:2]; wire [2:0] dis; wire [12:0] q [0:2]; wire [13:0] we [0:2], d [0:2]; wire [6:0] pad [0:2]; wire [13:0] rd, sc; wire [6:0] y;
    wire [4:0] s [0:2]; wire [2:0] dq; reg [4:0] t = 0;
    wire [4:0] pa = {pin_a[4] && t >= 8, pin_a[3:0]}, pb = {pin_b[4] && t >= 8, pin_b[3:0]}, pc = {pin_c[4] && t >= 8, pin_c[3:0]};
    always @(posedge clk) if (t != 5'd31) t <= t + 1;
    sampler_v54 u_s0 (.clk(clk), .pins(pa), .dis(lost == 0 ? x_dis[0] : dis[0]), .s1(s[0]), .dis_q(dq[0]));
    sampler_v54 u_s1 (.clk(clk), .pins(pb), .dis(lost == 1 ? x_dis[1] : dis[1]), .s1(s[1]), .dis_q(dq[1]));
    sampler_v54 u_s2 (.clk(clk), .pins(pc), .dis(lost == 2 ? x_dis[2] : dis[2]), .s1(s[2]), .dis_q(dq[2]));
    wire [13:0] lc = lost >= 6 && lost < 20 ? 14'd1 << (lost - 6) : 14'd0;
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        wire [N-1:0] xs = x_st[N*g +: N]; wire [4:0] xp = x_s[5*g +: 5];
        radlink_lane_v54 u (.clk(clk), .bist_here(g == 1), .s1_a(lost == 3 ? xp : s[0]), .s1_b(lost == 4 ? xp : s[1]), .s1_c(lost == 5 ? xp : s[2]),
            .st_a(lost == 0 ? xs : st[0]), .st_b(lost == 1 ? xs : st[1]), .st_c(lost == 2 ? xs : st[2]), .st_out(st[g]), .dis_out(dis[g]),
            .dis_q({lost == 5 ? x_dq[g] : dq[2], lost == 4 ? x_dq[g] : dq[1], lost == 3 ? x_dq[g] : dq[0]}),
            .rd_code((rd & ~lc) | (x_rd[14*g +: 14] & lc)), .sc_code((sc & ~lc) | (x_sc[14*g +: 14] & lc)), .mem_q(q[g]), .mem_we(we[g]), .mem_d(d[g]), .tx_pins(y[5:3]), .pad_out(pad[g]));
    end
    for (g = 0; g < 14; g = g + 1) begin : m
        wire [14:0] x = x_q[15*g +: 15];
        mem_col_v53 c (.clk(clk), .q_a(lost == 0 ? x[14:2] : q[0]), .q_b(lost == 1 ? x[14:2] : q[1]), .q_c(lost == 2 ? x[14:2] : q[2]),
            .d_a(lost == 0 ? x[1:0] : {we[0][g], d[0][g]}), .d_b(lost == 1 ? x[1:0] : {we[1][g], d[1][g]}), .d_c(lost == 2 ? x[1:0] : {we[2][g], d[2][g]}), .rd_bit(rd[g]), .sc_bit(sc[g]));
        always @(posedge clk) if (t >= 8 && t <= 12 && lost != 6 + g) assert (!rd[g] && !sc[g]);
    end endgenerate
    tmr_maj_v51 #(.WIDTH(7)) u_pad (.a(lost == 0 ? x_pad : pad[0]), .b(lost == 1 ? x_pad : pad[1]), .c(lost == 2 ? x_pad : pad[2]), .y(y));
    wire [2:0] ok = ~{lost == 2, lost == 1, lost == 0};
    // From cycle 8 on: each good lane is fully reset, except for the history of the pins. The registers that do not start at zero are checked below
    localparam [N-1:0] ZERO = {{38{1'b1}}, 17'd0, 1'b0, {60{1'b1}}, 16'd0, {70{1'b1}}, {42{1'b1}}, 2'b11, 10'd0, {9{1'b1}}, {17{1'b1}}};
    integer i;
    always @(posedge clk) if (t >= 8 && t <= 12) begin
        for (i = 0; i < 3; i = i + 1) if (ok[i]) begin
            assert ((st[i] & ZERO) == 0);
            assert (st[i][226] && st[i][165:150] == 16'hFFFF && st[i][35:28] == 8'hFF && st[i][27:26] == 0);      // no frame open, CRC and scrambler
        end
        if (lost > 2) assert (((st[0] ^ st[1]) & ~{38'd0, 2'b11, 11'd0, 5'h1F, 227'd0}) == 0 && ((st[1] ^ st[2]) & ~{38'd0, 2'b11, 11'd0, 5'h1F, 227'd0}) == 0);
        if (lost == 0) assert (st[1] == st[2]); if (lost == 1) assert (st[0] == st[2]); if (lost == 2) assert (st[0] == st[1]);
        cover (t == 10 && lost == 0); cover (t == 10 && lost == 4); cover (t == 10 && lost == 12);
    end
endmodule
`default_nettype wire
