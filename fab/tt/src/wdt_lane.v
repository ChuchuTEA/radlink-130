`default_nettype none

// Triplicated watchdog - one complete lane
//
// It watches a computer: if the computer stops kicking in time it is reset, and if three resets in a row do not help
// its power is cut. Same architecture as RadLink-130 v5.3: each lane is the whole chip, votes the state of the three
// lanes on its own (names that start with v_ are voted), computes its next state only from that vote, and has its own
// clock tree, which starts at the clk pin. The pins are sampled outside, by three samplers that also have their own.
//
//   BOOT  waits for the first kick, always with the longest deadline (1024 ticks)
//   RUN   every kick restarts the count. In window mode, one before 1/4 of the deadline is also a fault
//   RESET sys_rst_n at 0 for 8 ticks
//   CUT   sys_rst_n at 0 and pwr_cut at 1 for 64 ticks
//
// A reset or a cut that has started always finishes, even if en goes low: if the computer drives en, cutting its power
// would also end the cut. The deadline is read with every accepted kick, so changing tsel does not touch the one that
// is running. One tick is 2**PRE_W cycles: about 1 ms with a 32.768 kHz crystal and PRE_W = 5.
(* keep_hierarchy *)
module wdt_lane #(
    parameter integer PRE_W = 5
) (
    input  wire              clk,       // straight from the pin
    input  wire [5:0]        s1_a,      // the pins {rst_n, en, win, tsel[1:0], kick}, as each sampler saw them
    input  wire [5:0]        s1_b,
    input  wire [5:0]        s1_c,
    input  wire [38+PRE_W:0] st_a,
    input  wire [38+PRE_W:0] st_b,
    input  wire [38+PRE_W:0] st_c,
    output wire [38+PRE_W:0] st_out,
    output wire              dis_out,   // this lane differs from the vote
    input  wire [2:0]        dis_q,     // the flags of the three lanes, one cycle later, from the samplers
    output wire [3:0]        pad_out    // {sys_rst_n, pwr_cut, warn, seu}
);
    localparam [1:0] BOOT = 2'd0, RUN = 2'd1, RESET = 2'd2, CUT = 2'd3;

    wire ck;
    clk_root_v53 u_ck (.a(clk), .y(ck));

    // ---- State of this lane, and the same state after the vote ----
    reg [5:0]       h1, h2, h3;         // the last three samples of each pin
    reg             rst_q, kick_q;
    reg [PRE_W-1:0] pre;
    reg [9:0]       tmr;
    reg [1:0]       st, fails;
    reg [2:0]       pads;
    reg [1:0]       ts;                 // deadline in force

    wire [5:0]       v_s1, v_h1, v_h2, v_h3;
    wire             v_rst, v_kick;
    wire [PRE_W-1:0] v_pre;
    wire [9:0]       v_tmr;
    wire [1:0]       v_st, v_fails;
    wire [2:0]       v_pads;
    wire [1:0]       v_ts;
    wire [38+PRE_W:0] v;

    assign st_out = {h1, h2, h3, rst_q, kick_q, pre, tmr, st, fails, pads, ts};
    tmr_maj_v51 #(.WIDTH(6))        u_pin_vote   (.a(s1_a), .b(s1_b), .c(s1_c), .y(v_s1));
    tmr_maj_v51 #(.WIDTH(39+PRE_W)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v));
    assign {v_h1, v_h2, v_h3, v_rst, v_kick, v_pre, v_tmr, v_st, v_fails, v_pads, v_ts} = v;
    assign dis_out = (st_out != v);

    // ---- Pins: the sample is stored and voted before it is used, then the majority of the last three ----
    wire [5:0] f = (v_h1 & v_h2) | (v_h2 & v_h3) | (v_h1 & v_h3);
    wire       en, win, kick;
    wire [1:0] tsel;
    assign {en, win, tsel, kick} = f[4:0];

    always @(posedge ck) begin          // no reset: these registers produce it
        h1    <= v_s1;
        h2    <= v_h1;
        h3    <= v_h2;
        rst_q <= f[5];
    end

    // ---- Count ----
    wire       tick  = &v_pre;
    wire       edge_ = kick && !v_kick;
    wire [9:0] limit = (v_st == BOOT || v_ts == 2'd3) ? 10'd1023 : (v_ts == 2'd2) ? 10'd255 : (v_ts == 2'd1) ? 10'd63 : 10'd15;
    wire       late  = tick && (v_tmr >= limit);
    wire       early = win && edge_ && (v_st == RUN) && (v_tmr <= {2'b00, limit[9:2]});
    wire       bite  = (v_st == RESET) ? 1'b0 : (v_st == CUT) ? 1'b0 : (early || (late && !edge_));
    wire       done  = tick && ((v_st == RESET && v_tmr >= 10'd7) || (v_st == CUT && v_tmr >= 10'd63));
    wire       good  = edge_ && !early && (v_st == BOOT || v_st == RUN);
    wire [1:0] nx    = bite ? ((v_fails == 2'd3) ? CUT : RESET) : done ? BOOT : good ? RUN : v_st;
    wire       zero  = bite || done || good;

    always @(posedge ck) begin
        if (!v_rst || (!en && !v_st[1])) begin      // v_st[1]: RESET or CUT
            kick_q <= 1'b1;             // a kick pin stuck at 1 is not a kick
            pre    <= {PRE_W{1'b0}};
            tmr    <= 10'd0;
            st     <= BOOT;
            fails  <= 2'd0;
            pads   <= 3'b100;
            ts     <= 2'd0;
        end else begin
            kick_q <= kick;
            pre    <= zero ? {PRE_W{1'b0}} : v_pre + 1'b1;
            tmr    <= zero ? 10'd0 : v_tmr + {9'd0, tick};
            st     <= nx;
            ts     <= good ? tsel : v_ts;
            fails  <= bite ? v_fails + 2'd1 : good && (v_st == RUN) ? 2'd0 : v_fails;
            pads   <= {nx == BOOT || nx == RUN, nx == CUT, nx == RUN && !zero && (v_tmr >= limit - {2'b00, limit[9:2]})};
        end
    end

    // ---- Outputs ----
    reg seu;
    always @(posedge ck) seu <= |dis_q && v_rst;
    assign pad_out = {v_pads, seu};
endmodule

`default_nettype wire
