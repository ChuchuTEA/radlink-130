`default_nettype none

// Triplicated watchdog - whole chip: 3 lanes and 3 samplers, each with its own clock tree from the clk pin. Any one of the
// six can fail completely, clock included. Outside them there is only the final vote of the four outputs.
// TMR=0 leaves a single lane and a single sampler, to measure the cost
module wdt_top #(
    parameter integer TMR   = 1,
    parameter integer PRE_W = 5
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       en,
    input  wire       win,              // 1: a kick that comes too early is also a fault
    input  wire [1:0] tsel,             // deadline: 16, 64, 256 or 1024 ticks, read with every kick
    input  wire       kick,             // from the computer: the rising edge counts
    output wire       sys_rst_n,
    output wire       pwr_cut,
    output wire       warn,             // 3/4 of the deadline have passed
    output wire       seu               // a lane disagreed and was corrected
);
    localparam integer W = 39 + PRE_W;
    wire [5:0]   pins = {rst_n, en, win, tsel, kick};
    wire [5:0]   s1_a, s1_b, s1_c;
    wire [W-1:0] st_a, st_b, st_c;
    wire [2:0]   dis, dis_q;
    wire [3:0]   pad_a, pad_b, pad_c, pad;
    assign {sys_rst_n, pwr_cut, warn, seu} = pad;

    (* keep_hierarchy *)
    sampler_v53 #(.W(6)) u_smp_a (.clk(clk), .pins(pins), .dis(dis[0]), .s1(s1_a), .dis_q(dis_q[0]));
    (* keep_hierarchy *)
    wdt_lane #(.PRE_W(PRE_W)) u_lane_a (.clk(clk), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a), .dis_out(dis[0]), .dis_q(dis_q), .pad_out(pad_a));
    generate
        if (TMR == 1) begin : gen_tmr
            (* keep_hierarchy *)
            sampler_v53 #(.W(6)) u_smp_b (.clk(clk), .pins(pins), .dis(dis[1]), .s1(s1_b), .dis_q(dis_q[1]));
            (* keep_hierarchy *)
            sampler_v53 #(.W(6)) u_smp_c (.clk(clk), .pins(pins), .dis(dis[2]), .s1(s1_c), .dis_q(dis_q[2]));
            (* keep_hierarchy *)
            wdt_lane #(.PRE_W(PRE_W)) u_lane_b (.clk(clk), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b), .dis_out(dis[1]), .dis_q(dis_q), .pad_out(pad_b));
            (* keep_hierarchy *)
            wdt_lane #(.PRE_W(PRE_W)) u_lane_c (.clk(clk), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c), .dis_out(dis[2]), .dis_q(dis_q), .pad_out(pad_c));
            tmr_maj_v51 #(.WIDTH(4)) u_pad_vote (.a(pad_a), .b(pad_b), .c(pad_c), .y(pad));
        end else begin : gen_single
            assign {s1_b, s1_c}          = {2{s1_a}};
            assign {st_b, st_c}          = {2{st_a}};
            assign {pad_b, pad_c}        = {2{pad_a}};
            wire unused_ok               = &{1'b0, pad_b, pad_c, dis[2:1]};
            assign {dis[2:1], dis_q[2:1]} = 4'b0000;
            assign pad                   = pad_a;
        end
    endgenerate
endmodule

`default_nettype wire
