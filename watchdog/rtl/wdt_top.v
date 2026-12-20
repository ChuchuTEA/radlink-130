`default_nettype none

// Triplicated watchdog - whole chip. TMR=0 leaves a single lane, to measure the cost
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
    localparam integer W = 33 + PRE_W;
    wire [5:0]   pins = {rst_n, en, win, tsel, kick};
    wire [5:0]   s2_a, s2_b, s2_c;
    wire [W-1:0] st_a, st_b, st_c;
    wire [2:0]   dis;
    wire [3:0]   pad_a, pad_b, pad_c, pad;
    assign {sys_rst_n, pwr_cut, warn, seu} = pad;

    (* keep_hierarchy *)
    wdt_lane #(.PRE_W(PRE_W)) u_lane_a (.clk(clk), .pins(pins), .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_a),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a), .dis(dis), .dis_out(dis[0]), .pad_out(pad_a));
    generate
        if (TMR == 1) begin : gen_tmr
            (* keep_hierarchy *)
            wdt_lane #(.PRE_W(PRE_W)) u_lane_b (.clk(clk), .pins(pins), .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_b),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b), .dis(dis), .dis_out(dis[1]), .pad_out(pad_b));
            (* keep_hierarchy *)
            wdt_lane #(.PRE_W(PRE_W)) u_lane_c (.clk(clk), .pins(pins), .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c), .dis(dis), .dis_out(dis[2]), .pad_out(pad_c));
            tmr_maj_v51 #(.WIDTH(4)) u_pad_vote (.a(pad_a), .b(pad_b), .c(pad_c), .y(pad));
        end else begin : gen_single
            assign {s2_b, s2_c}   = {2{s2_a}};
            assign {st_b, st_c}   = {2{st_a}};
            assign {pad_b, pad_c} = {2{pad_a}};
            wire unused_ok        = &{1'b0, pad_b, pad_c};
            assign dis[2:1]       = 2'b00;
            assign pad            = pad_a;
        end
    endgenerate
endmodule

`default_nettype wire
