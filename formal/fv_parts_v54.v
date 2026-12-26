`default_nettype none
// RadLink-130 v5.4 - One part can be lost for good, even with asynchronous pins and a part that lies to each reader in a different way.
//
// Theorem, with no limit of cycles. One lane or one sampler, any of them, is replaced by garbage: in every cycle, each reader of its
// outputs sees a different arbitrary value. On top of that, each sampler catches whatever it catches from the pins, with no agreement
// between them. Even so, cycle by cycle:
//   1. the chip transmits exactly the same as a healthy chip of a single lane that sampled the pins in a legal way (if the good samplers
//      saw the same value, that one; if not, one of the two);
//   2. the good lanes stay equal in every register, the SEU counter included. They never part ways.
// The good lanes start equal: fv_start_v54 proves that the reset leaves them so. The memory columns are covered in fv_fifo_v54 and, on the
// gates of the finished chip, in tools/lanecheck.py, together with the clock.
// The self-test of the vote (0x0D) stays off: its job is to push a lane aside.
module fv_parts_v54 (
    input wire       clk,
    input wire [4:0] pin_a, pin_b, pin_c        // the same pins, as each sampler catches them
);
    (* anyconst *) wire [2:0] lost;             // 0-2: that lane; 3-5: that sampler; 6-7: none
    localparam N = 283;

    // What reader i sees of the lost part. Readers 0-2 are the lanes; the samplers read only the flag of their lane
    (* anyseq *) wire [N-1:0] x_st0, x_st1, x_st2;
    (* anyseq *) wire [4:0]   x_s0, x_s1, x_s2;
    (* anyseq *) wire [2:0]   x_dq, x_dis;
    (* anyseq *) wire [6:0]   x_pad;
    wire [N-1:0] x_st [0:2];
    wire [4:0]   x_s  [0:2];
    assign {x_st[0], x_st[1], x_st[2]} = {x_st0, x_st1, x_st2};
    assign {x_s[0], x_s[1], x_s[2]}    = {x_s0, x_s1, x_s2};

    wire [N-1:0] st [0:2];
    wire [2:0]   dis;
    wire [12:0]  q [0:2];
    wire [13:0]  we [0:2], d [0:2];
    wire [6:0]   pad [0:2];
    wire [13:0]  rd, sc;
    wire [6:0]   y;

    // ---- Samplers ----
    wire [4:0] s [0:2];
    wire [2:0] dq;
    sampler_v54 u_s0 (.clk(clk), .pins(pin_a), .dis(lost == 0 ? x_dis[0] : dis[0]), .s1(s[0]), .dis_q(dq[0]));
    sampler_v54 u_s1 (.clk(clk), .pins(pin_b), .dis(lost == 1 ? x_dis[1] : dis[1]), .s1(s[1]), .dis_q(dq[1]));
    sampler_v54 u_s2 (.clk(clk), .pins(pin_c), .dis(lost == 2 ? x_dis[2] : dis[2]), .s1(s[2]), .dis_q(dq[2]));

    // ---- Lanes ----
    wire [4:0] seen [0:2];                      // the vote of the samples, in each lane
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        wire [4:0] sa = lost == 3 ? x_s[g] : s[0];
        wire [4:0] sb = lost == 4 ? x_s[g] : s[1];
        wire [4:0] sc_= lost == 5 ? x_s[g] : s[2];
        assign seen[g] = (sa & sb) | (sb & sc_) | (sa & sc_);
        radlink_lane_v54 u (
            .clk(clk), .bist_here(1'b0), .s1_a(sa), .s1_b(sb), .s1_c(sc_),
            .st_a(lost == 0 ? x_st[g] : st[0]), .st_b(lost == 1 ? x_st[g] : st[1]), .st_c(lost == 2 ? x_st[g] : st[2]),
            .st_out(st[g]), .dis_out(dis[g]),
            .dis_q({lost == 5 ? x_dq[g] : dq[2], lost == 4 ? x_dq[g] : dq[1], lost == 3 ? x_dq[g] : dq[0]}),
            .rd_code(rd), .sc_code(sc), .mem_q(q[g]), .mem_we(we[g]), .mem_d(d[g]), .tx_pins(y[5:3]), .pad_out(pad[g])
        );
    end endgenerate
    tmr_maj_v51 #(.WIDTH(7)) u_pad (.a(lost == 0 ? x_pad : pad[0]), .b(lost == 1 ? x_pad : pad[1]), .c(lost == 2 ? x_pad : pad[2]), .y(y));

    // ---- Healthy chip of a single lane ----
    // It samples what the three lanes ended up storing. That this is a legal sample is part of the theorem
    wire [4:0]   pick = (seen[0] & seen[1]) | (seen[1] & seen[2]) | (seen[0] & seen[2]);
    wire [N-1:0] st0; wire dis0; wire [12:0] q0; wire [13:0] we0, d0; wire [6:0] p0;
    radlink_lane_v54 u0 (
        .clk(clk), .bist_here(1'b0), .s1_a(pick), .s1_b(pick), .s1_c(pick), .st_a(st0), .st_b(st0), .st_c(st0), .st_out(st0),
        .dis_out(dis0), .dis_q(3'b000), .rd_code(rd), .sc_code(sc), .mem_q(q0), .mem_we(we0), .mem_d(d0), .tx_pins(p0[5:3]), .pad_out(p0)
    );
    // One memory for both: it is shown below that the good lanes give it the orders of the healthy chip in every cycle
    ecc_mem_v53 #(.TMR(0)) u_mem (.clk(clk), .q_a(q0), .q_b(q0), .q_c(q0), .we_a(we0), .we_b(we0), .we_c(we0), .d_a(d0), .d_b(d0), .d_c(d0),
        .rd_code(rd), .sc_code(sc));

    // Bits of the state: {tel 38, io 18, spi 61, crc 16, fifo 70, frm 42, pipe 2, scr 10, cnv 9, mon 17}
    // The SEU counter is there to be different when something fails: it is left out of the comparison with the healthy chip, with its pulse,
    // the register before it, the two that watch the samplers, and the MISO register and its shifter, which read it
    localparam [60:0]  M_SPI = ~{30'd0, 7'h7F, 8'd0, 1'b1, 15'd0};
    localparam [N-1:0] SAME  = {8'hFF, 8'd0, 16'hFFFF, 1'b0, 1'b1, 1'b0, 3'b111, 2'b00, 16'hFFFF, M_SPI, {16{1'b1}}, {70{1'b1}}, {42{1'b1}}, 2'b11, {10{1'b1}}, {9{1'b1}}, 1'b1, 1'b0, 15'h7FFF};
    // The places where a lost sampler gets in: the first stage of the pins, the two registers that watch it and the SEU pulse. Each lane may store something else, and the
    // next vote settles it
    localparam [N-1:0] DOOR  = {38'd0, 2'b11, 11'd0, 5'h1F, 61'd0, 16'd0, 70'd0, 42'd0, 2'd0, 10'd0, 9'd0, 1'b0, 1'b1, 15'd0};
    wire               smp   = lost >= 3 && lost <= 5;
    wire [N-1:0]       open  = smp ? DOOR : {N{1'b0}};
    wire [N-1:0]       v     = (st[0] & st[1]) | (st[1] & st[2]) | (st[0] & st[2]);

    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    integer i, j;
    wire [2:0] ok = ~{lost == 2, lost == 1, lost == 0};
    always @(*) if (!past) begin                // they start equal: after a reset they are
        for (i = 0; i < 3; i = i + 1) assume (!ok[i] || ((st[i] ^ st0) & SAME & ~open) == 0);
        for (i = 0; i < 3; i = i + 1) for (j = 0; j < 3; j = j + 1) assume (!ok[i] || !ok[j] || ((st[i] ^ st[j]) & ~open) == 0);
        if (smp) assume (((v ^ st0) & SAME) == 0);
    end
    always @(posedge clk) begin
        for (i = 0; i < 3; i = i + 1) if (ok[i]) begin
            assert (((st[i] ^ st0) & SAME & ~open) == 0);
            assert (q[i] == q0 && we[i] == we0);
            assert (((d[i] ^ d0) & we0) == 0);
            for (j = 0; j < i; j = j + 1) if (ok[j]) assert (((st[i] ^ st[j]) & ~open) == 0);
        end
        if (smp) assert (((v ^ st0) & SAME) == 0);
        assert (y[5:2] == p0[5:2] && y[0] == p0[0]);                        // tx_valid, c1, c2, busy, mbu_detected
        for (i = 0; i < 5; i = i + 1) begin                                 // the sample is legal
            if (lost != 3 && lost != 4 && s[0][i] == s[1][i] && (lost == 5 || s[1][i] == s[2][i])) assert (pick[i] == s[0][i]);
            if (lost == 3 && s[1][i] == s[2][i]) assert (pick[i] == s[1][i]);
            if (lost == 4 && s[0][i] == s[2][i]) assert (pick[i] == s[0][i]);
        end
        cover (past && y[5] && lost == 1 && x_st[0] != x_st[2]);
        cover (past && y[5] && smp && st[0] != st[1] && st[1] != st[2]);
    end
endmodule
`default_nettype wire
