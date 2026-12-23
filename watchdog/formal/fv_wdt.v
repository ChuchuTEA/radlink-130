`default_nettype none
// Triplicated watchdog - proofs with no cycle limit (induction), on the RTL

// ---- 1. What the watchdog does, measured from outside with separate counters (one lane) ----
module fv_wdt_func (input wire clk, input wire rst_n, en, win, kick, input wire [1:0] tsel);
    localparam W = 44;
    reg ini = 1'b1; reg [2:0] n = 3'd0;
    always @(posedge clk) begin ini <= 1'b0; if (n != 3'd7) n <= n + 3'd1; end
    reg [5:0] s1; always @(posedge clk) s1 <= {rst_n, en, win, tsel, kick};
    wire [W-1:0] st; wire d; wire [3:0] pad;
    wdt_lane u (.clk(clk), .s1_a(s1), .s1_b(s1), .s1_c(s1), .st_a(st), .st_b(st), .st_c(st), .st_out(st), .dis_out(d), .dis_q(3'b000), .pad_out(pad));
    wire [5:0] h1, h2, h3; wire rq, kq; wire [4:0] pre; wire [9:0] tmr; wire [1:0] e, fa; wire [2:0] pads; wire [1:0] ts;
    assign {h1, h2, h3, rq, kq, pre, tmr, e, fa, pads, ts} = st;
    always @(*) if (ini) assume (!rq);                         // starts in reset
    wire [5:0] f = (h1 & h2) | (h2 & h3) | (h1 & h3);
    wire sys = pads[2], cut = pads[1], kick_ok = f[0] && !kq, alive = rq && (f[4] || !sys);    // a reset that has started ignores en
    always @(*) if (n != 3'd7) assume (!rq);

    reg [15:0] g = 0;                                          // cycles with the computer running and no accepted kick
    reg [11:0] r = 0;                                          // cycles with the computer in reset
    reg [1:0]  failed = 0;                                      // resets in a row without two good kicks
    reg        sysq = 1, cutq = 0, vq = 0;
    reg [1:0]  gt = 0;                                         // deadline read with the last accepted kick
    wire [15:0] deadline = (gt == 3) ? 16'd32768 : (gt == 2) ? 16'd8192 : (gt == 1) ? 16'd2048 : 16'd512;
    wire run = (e == 2'd1);
    wire too_soon = run && f[3] && kick_ok && (g < deadline / 4);
    wire bites = sys && (too_soon || (g == (run ? deadline : 16'd32768) - 16'd1 && !kick_ok));   // seen from outside
    always @(posedge clk) begin
        if (alive && sys && kick_ok && !too_soon) gt <= f[2:1];
        sysq <= sys; cutq <= cut; vq <= alive;
        g <= (!alive || !sys || kick_ok) ? 16'd0 : g + 16'd1;
        r <= (!alive || sys) ? 12'd0 : r + 12'd1;
        failed <= !alive ? 2'd0 : bites ? failed + 2'd1 : (kick_ok && run) ? 2'd0 : failed;   // 3 + 1 = 0: it starts again after a cut
    end
    always @(*) if (!ini) begin
        // Invariants that tie the outside counters to the inside ones
        if (sys) assert (g == {1'b0, tmr, pre}); else assert (r == {tmr[6:0], pre});
        assert (sys == (e == 2'd0 || e == 2'd1)); assert (cut == (e == 2'd3)); if (!sys) assert (tmr < 64);
        if (e == 2'd2) assert (tmr < 8);
        // A. A computer that stops kicking is always reset: it never runs longer than one deadline without a kick
        if (sys) assert (g < 16'd32768); if (run) assert (g < deadline);
        assert (fa == failed); if (run) assert (ts == gt);
        // Early warning: only while running, and only in the last quarter of the deadline
        if (pads[0]) assert (run && g >= deadline - deadline / 4);
        // B. A power cut always includes the reset
        if (cut) assert (!sys);
    end
    always @(posedge clk) if (!ini && vq && $past(!ini)) begin
        // C. A reset lasts exactly 256 cycles (8 ticks) and a cut 2048 (64 ticks)
        if (!sysq && sys) assert ($past(r) == (cutq ? 12'd2047 : 12'd255));
        // D. No reset without a cause: a whole deadline without a kick, or a kick that came too early in window mode
        if (sysq && !sys) assert (($past(g) == ($past(run) ? deadline - 16'd1 : 16'd32767) && !$past(kick_ok)) ||
                                  ($past(run && f[3] && kick_ok) && $past(g) < deadline / 4));
        // E. The power is cut after three failed resets, and never before
        if (sysq && !sys) assert (cut == ($past(failed) == 2'd3));
    end
    always @(posedge clk) begin cover (n == 7 && run && g == 3); cover (n == 7 && e == 2'd2 && r == 1); end
endmodule

// ---- 2. One lane or one sampler is lost forever, and lies to each reader in a different way, with asynchronous pins ----
// The rest does exactly what a healthy watchdog with a single lane does, if that one samples the pins in a legal way
module fv_wdt_part (input wire clk, input wire [5:0] pin_a, pin_b, pin_c,     // the same pins, as each sampler catches them
    input wire [131:0] x_st, input wire [17:0] x_s1, input wire [2:0] x_dis, x_dq, input wire [3:0] x_pad);
    (* anyconst *) wire [2:0] lost;                             // 0-2: that lane; 3-5: that sampler; 6-7: none
    wire smp = lost >= 3 && lost <= 5;
    reg past = 1'b0; always @(posedge clk) past <= 1'b1;
    reg [5:0] s [0:2]; reg [2:0] dq; wire [2:0] dis; wire [43:0] st [0:2]; wire [3:0] pad [0:2]; wire [5:0] seen [0:2];
    always @(posedge clk) begin
        s[0] <= pin_a; s[1] <= pin_b; s[2] <= pin_c;
        dq <= {lost == 2 ? x_dis[2] : dis[2], lost == 1 ? x_dis[1] : dis[1], lost == 0 ? x_dis[0] : dis[0]};
    end
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        wire [43:0] x = x_st[44*g +: 44]; wire [5:0] xs = x_s1[6*g +: 6];
        wire [5:0] sa = lost == 3 ? xs : s[0], sb = lost == 4 ? xs : s[1], sc = lost == 5 ? xs : s[2];
        assign seen[g] = (sa & sb) | (sb & sc) | (sa & sc);
        wdt_lane u (.clk(clk), .s1_a(sa), .s1_b(sb), .s1_c(sc), .st_a(lost == 0 ? x : st[0]), .st_b(lost == 1 ? x : st[1]), .st_c(lost == 2 ? x : st[2]),
            .st_out(st[g]), .dis_out(dis[g]), .dis_q({lost == 5 ? x_dq[g] : dq[2], lost == 4 ? x_dq[g] : dq[1], lost == 3 ? x_dq[g] : dq[0]}), .pad_out(pad[g]));
    end endgenerate
    wire [3:0] y; tmr_maj_v51 #(.WIDTH(4)) v (.a(lost == 0 ? x_pad : pad[0]), .b(lost == 1 ? x_pad : pad[1]), .c(lost == 2 ? x_pad : pad[2]), .y(y));
    // The healthy one samples what the lanes ended up storing. That this is a legal sample is part of the proof
    wire [5:0] pick = (seen[0] & seen[1]) | (seen[1] & seen[2]) | (seen[0] & seen[2]);
    wire [43:0] st0; wire d0; wire [3:0] pad0;
    wdt_lane u0 (.clk(clk), .s1_a(pick), .s1_b(pick), .s1_c(pick), .st_a(st0), .st_b(st0), .st_c(st0), .st_out(st0), .dis_out(d0), .dis_q(3'b000), .pad_out(pad0));
    // A lost sampler gets into the first sample of each lane; the next vote settles it
    wire [43:0] open = smp ? {6'h3F, 38'd0} : 44'd0;
    wire [43:0] vote = (st[0] & st[1]) | (st[1] & st[2]) | (st[0] & st[2]);
    wire [2:0] ok = ~{lost == 2, lost == 1, lost == 0};
    integer i;
    always @(*) if (!past) begin
        for (i = 0; i < 3; i = i + 1) assume (!ok[i] || ((st[i] ^ st0) & ~open) == 0);
        if (smp) assume (vote == st0);
    end else begin
        for (i = 0; i < 3; i = i + 1) assert (!ok[i] || ((st[i] ^ st0) & ~open) == 0);
        if (smp) assert (vote == st0);
        assert (y[3:1] == pad0[3:1]);                           // seu reports the fault, so it does not have to match
        for (i = 0; i < 6; i = i + 1) begin                     // the sample is legal: if the good samplers agree, that is it
            if (!smp && s[0][i] == s[1][i] && s[1][i] == s[2][i]) assert (pick[i] == s[0][i]);
            if (lost == 3 && s[1][i] == s[2][i]) assert (pick[i] == s[1][i]);
            if (lost == 4 && s[0][i] == s[2][i]) assert (pick[i] == s[0][i]);
            if (lost == 5 && s[0][i] == s[1][i]) assert (pick[i] == s[0][i]);
        end
    end
endmodule

// ---- 3. From any three states, the state and outputs of the three lanes are equal one cycle later ----
module fv_wdt_heal (input wire clk, input wire [5:0] s1_a, s1_b, s1_c, input wire [2:0] dis_q);
    reg past = 1'b0; always @(posedge clk) past <= 1'b1;
    wire [43:0] st [0:2]; wire [2:0] d; wire [3:0] o [0:2];
    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        wdt_lane u (.clk(clk), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c), .st_a(st[0]), .st_b(st[1]), .st_c(st[2]), .st_out(st[g]), .dis_out(d[g]), .dis_q(dis_q), .pad_out(o[g]));
    end endgenerate
    always @(posedge clk) if (past) begin
        assert (st[0] == st[1] && st[1] == st[2] && o[0] == o[1] && o[1] == o[2] && d == 3'b000);
        cover ($past(st[0] != st[1] && st[1] != st[2]));
    end
endmodule
`default_nettype wire
