`default_nettype none
// RadLink-130 v5.3 - Power on with one part already lost.
//
// fv_parts_v53 starts from good lanes that are equal to each other and to the healthy chip, "after a reset they are". This proves it.
// Nothing is supposed here: every register and the whole memory start with any value, one part (a lane, a sampler or a memory column) is
// dead from the first moment and tells each reader a different thing, and rst_n stays low for 8 cycles. From the last cycle of the reset to
// the third one after it, the good lanes hold the values of the reset, and they are equal.
// It is bounded because the fact is bounded: from any state, in cycles 7 to 11.
// Written by the independent review of v5.3.
module fv_start_v53 (input wire clk, input wire [4:0] pin_a, pin_b, pin_c);
    (* anyconst *) wire [4:0] lost;             // 0-2: that lane; 3-5: that sampler; 6-19: that column of the memory
    localparam N = 280;
    (* anyseq *) wire [3*N-1:0] x_st; (* anyseq *) wire [14:0] x_s; (* anyseq *) wire [2:0] x_dq, x_dis; (* anyseq *) wire [6:0] x_pad;
    (* anyseq *) wire [209:0] x_q; (* anyseq *) wire [41:0] x_rd, x_sc;
    wire [N-1:0] st [0:2]; wire [2:0] dis; wire [12:0] q [0:2]; wire [13:0] we [0:2], d [0:2]; wire [6:0] pad [0:2]; wire [13:0] rd, sc; wire [6:0] y;
    reg [4:0] s [0:2]; reg [2:0] dq; reg [4:0] t = 0;
    wire [4:0] pa = {pin_a[4] && t >= 8, pin_a[3:0]}, pb = {pin_b[4] && t >= 8, pin_b[3:0]}, pc = {pin_c[4] && t >= 8, pin_c[3:0]};
    always @(posedge clk) begin
        if (t != 5'd31) t <= t + 1;
        s[0] <= pa; s[1] <= pb; s[2] <= pc;
        dq[0] <= lost == 0 ? x_dis[0] : dis[0]; dq[1] <= lost == 1 ? x_dis[1] : dis[1]; dq[2] <= lost == 2 ? x_dis[2] : dis[2];
    end
    wire [13:0] lc = lost >= 6 && lost < 20 ? 14'd1 << (lost - 6) : 14'd0;
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        wire [N-1:0] xs = x_st[N*g +: N]; wire [4:0] xp = x_s[5*g +: 5];
        radlink_lane_v53 u (.clk(clk), .bist_here(g == 1), .s1_a(lost == 3 ? xp : s[0]), .s1_b(lost == 4 ? xp : s[1]), .s1_c(lost == 5 ? xp : s[2]),
            .st_a(lost == 0 ? xs : st[0]), .st_b(lost == 1 ? xs : st[1]), .st_c(lost == 2 ? xs : st[2]), .st_out(st[g]), .dis_out(dis[g]),
            .dis_q({lost == 5 ? x_dq[g] : dq[2], lost == 4 ? x_dq[g] : dq[1], lost == 3 ? x_dq[g] : dq[0]}),
            .rd_code((rd & ~lc) | (x_rd[14*g +: 14] & lc)), .sc_code((sc & ~lc) | (x_sc[14*g +: 14] & lc)), .mem_q(q[g]), .mem_we(we[g]), .mem_d(d[g]), .tx_pins(y[5:3]), .pad_out(pad[g]));
    end
    for (g = 0; g < 14; g = g + 1) begin : m
        wire [14:0] x = x_q[15*g +: 15];
        mem_col_v53 c (.clk(clk), .q_a(lost == 0 ? x[14:2] : q[0]), .q_b(lost == 1 ? x[14:2] : q[1]), .q_c(lost == 2 ? x[14:2] : q[2]),
            .d_a(lost == 0 ? x[1:0] : {we[0][g], d[0][g]}), .d_b(lost == 1 ? x[1:0] : {we[1][g], d[1][g]}), .d_c(lost == 2 ? x[1:0] : {we[2][g], d[2][g]}), .rd_bit(rd[g]), .sc_bit(sc[g]));
        always @(posedge clk) if (t >= 7 && t <= 11 && lost != 6 + g) assert (!rd[g] && !sc[g]);
    end endgenerate
    tmr_maj_v51 #(.WIDTH(7)) u_pad (.a(lost == 0 ? x_pad : pad[0]), .b(lost == 1 ? x_pad : pad[1]), .c(lost == 2 ? x_pad : pad[2]), .y(y));
    wire [2:0] ok = ~{lost == 2, lost == 1, lost == 0};
    // From cycle 7 on: each good lane is fully reset, except for the history of the pins and the SEU counter, which are checked below
    localparam [N-1:0] ZERO = {38'h3FFFFFFFFF, 16'd0, 62'h3FFFFFFFFFFFFFFF, 16'd0, {69{1'b1}}, {42{1'b1}}, 2'b11, 10'd0, {9{1'b1}}, 16'hFFFF};
    integer i;
    always @(posedge clk) if (t >= 7 && t <= 11) begin
        for (i = 0; i < 3; i = i + 1) if (ok[i]) begin
            assert ((st[i] & ZERO) == 0);
            assert (st[i][163:148] == 16'hFFFF && st[i][34:27] == 8'hFF && st[i][26:25] == 0);
        end
        if (lost > 2) assert (((st[0] ^ st[1]) & ~{38'd0, 11'd0, 5'h1F, 226'd0}) == 0 && ((st[1] ^ st[2]) & ~{38'd0, 11'd0, 5'h1F, 226'd0}) == 0);
        if (lost == 0) assert (st[1] == st[2]); if (lost == 1) assert (st[0] == st[2]); if (lost == 2) assert (st[0] == st[1]);
        cover (t == 9 && lost == 0); cover (t == 9 && lost == 4); cover (t == 9 && lost == 12);
    end
endmodule
`default_nettype wire
