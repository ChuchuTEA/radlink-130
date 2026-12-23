/*
 * Copyright (c) 2026 Tomás Ezequiel Arancibia
 * SPDX-License-Identifier: Apache-2.0
 *
 * A watchdog that keeps working while one third of it is broken, next to one that does not.
 *
 * Two watchdogs watch the same kick signal. The first is made of three lanes and three samplers, each with its own clock tree. The second is a
 * single lane. Three switches break one lane of the first, on purpose and for as long as they are on: every output of that lane becomes
 * noise, or its clock stops. The same switches break the single one when they point at lane A.
 */
`default_nettype none

// Clock switch: passes the clock, or leaves it high. It belongs to one lane, so a glitch when it moves stays in that lane
(* keep_hierarchy *)
module clk_stop (input wire a, input wire stop, output wire y);
    assign y = a | stop;
endmodule

// One lane of the watchdog with the means to break it. Everything that breaks lane X is inside lane X: no gate here is shared
(* keep_hierarchy *)
module breakable_lane #(
    parameter [1:0]   ID   = 2'd1,          // 1: A, 2: B, 3: C
    parameter integer W    = 44,
    parameter [15:0]  SEED = 16'hACE1
) (
    input  wire         clk,
    input  wire [2:0]   broken,             // {stop the clock, which lane}. Straight from the switches
    input  wire [5:0]   s1_a, s1_b, s1_c,
    input  wire [W-1:0] st_a, st_b, st_c,
    output wire [W-1:0] st_out,
    output wire         dis_out,
    input  wire [2:0]   dis_q,
    output wire [3:0]   pad_out
);
    wire         me    = (broken[1:0] == ID);
    wire         stop  = me &&  broken[2];
    wire         noisy = me && !broken[2];
    wire         ck;
    wire [W-1:0] st;
    wire [3:0]   pad;
    clk_stop u_stop (.a(clk), .stop(stop), .y(ck));
    wdt_lane u_core (
        .clk(ck), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c), .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st), .dis_out(dis_out), .dis_q(dis_q), .pad_out(pad)
    );

    // Noise: a 16-bit shift register with feedback. It stays at zero until somebody breaks the lane
    reg  [15:0] n;
    always @(posedge ck) n <= me ? {n[14:0], ~(n[15] ^ n[13] ^ n[12] ^ n[10])} : 16'd0;
    wire [W+3:0] noise = {3{n ^ SEED}};
    assign st_out  = noisy ? noise[W-1:0]   : st;
    assign pad_out = noisy ? noise[W+3:W]   : pad;
endmodule

module tt_um_chuchutea_lost_lane (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);
    localparam W = 44;
    wire [5:0]   pins   = {rst_n, ui_in[1], ui_in[2], ui_in[4:3], ui_in[0]};      // {rst_n, en, win, tsel, kick}
    wire [2:0]   broken = ui_in[7:5];

    // ---- Three lanes and three samplers: any one of the six can be lost ----
    wire [5:0]   s1_a, s1_b, s1_c;
    wire [W-1:0] st_a, st_b, st_c;
    wire [2:0]   dis, dis_q;
    wire [3:0]   pad_a, pad_b, pad_c;
    (* keep_hierarchy *) sampler_v53 #(.W(6)) u_smp_a (.clk(clk), .pins(pins), .dis(dis[0]), .s1(s1_a), .dis_q(dis_q[0]));
    (* keep_hierarchy *) sampler_v53 #(.W(6)) u_smp_b (.clk(clk), .pins(pins), .dis(dis[1]), .s1(s1_b), .dis_q(dis_q[1]));
    (* keep_hierarchy *) sampler_v53 #(.W(6)) u_smp_c (.clk(clk), .pins(pins), .dis(dis[2]), .s1(s1_c), .dis_q(dis_q[2]));
    (* keep_hierarchy *) breakable_lane #(.ID(2'd1), .SEED(16'hACE1)) u_lane_a (.clk(clk), .broken(broken), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a), .dis_out(dis[0]), .dis_q(dis_q), .pad_out(pad_a));
    (* keep_hierarchy *) breakable_lane #(.ID(2'd2), .SEED(16'h1D0F)) u_lane_b (.clk(clk), .broken(broken), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b), .dis_out(dis[1]), .dis_q(dis_q), .pad_out(pad_b));
    (* keep_hierarchy *) breakable_lane #(.ID(2'd3), .SEED(16'h73C6)) u_lane_c (.clk(clk), .broken(broken), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c), .dis_out(dis[2]), .dis_q(dis_q), .pad_out(pad_c));
    tmr_maj_v51 #(.WIDTH(4)) u_pad_vote (.a(pad_a), .b(pad_b), .c(pad_c), .y({uo_out[0], uo_out[1], uo_out[2], uo_out[3]}));

    // ---- The same watchdog with a single lane, for comparison ----
    wire [5:0]   s1_s;
    wire [W-1:0] st_s;
    wire         dis_s, dq_s, seu_s;
    sampler_v53 #(.W(6)) u_smp_single (.clk(clk), .pins(pins), .dis(dis_s), .s1(s1_s), .dis_q(dq_s));
    (* keep_hierarchy *) breakable_lane #(.ID(2'd1), .SEED(16'hACE1)) u_single (.clk(clk), .broken(broken), .s1_a(s1_s), .s1_b(s1_s), .s1_c(s1_s),
        .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s), .dis_out(dis_s), .dis_q({3{dq_s}}), .pad_out({uo_out[4], uo_out[5], uo_out[6], seu_s}));
    assign uo_out[7] = st_s[23];                                    // beats while the single one works

    // ---- To see it on a logic analyser: what each lane says before the vote ----
    assign uio_out = {2'b00, pad_c[3], pad_b[3], pad_a[3], dis_q};
    assign uio_oe  = 8'hFF;
    wire _unused = &{ena, uio_in, seu_s, 1'b0};
endmodule
`default_nettype wire
