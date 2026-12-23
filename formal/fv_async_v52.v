`default_nettype none
// Control for fv_parts_v53: the same question, asked to v5.2. It has to FAIL.
//
// In v5.2 each lane samples the pins for itself. Lane A is lost and tells each reader something different. A pin changes right at the
// clock edge, and lanes B and C catch it differently: one the old value, the other the new one. The vote is then the word of the lost
// lane, and each one hears another word. Five cycles are enough for two good lanes to part ways.
module fv_async_v52 (
    input wire        clk,
    input wire [4:0]  pin_b, pin_c,             // the same pins, as each good lane catches them
    input wire [4:0]  now,                      // what the pins hold
    input wire [13:0] rd, sc,
    input wire [2:0]  tx
);
    (* anyseq *) wire [256:0] x_b, x_c;
    (* anyseq *) wire [4:0]   xs_b, xs_c;
    (* anyseq *) wire         xd_b, xd_c;
    wire [256:0] st_b, st_c;
    wire [4:0]   s2_b, s2_c;
    wire         dis_b, dis_c;
    wire [12:0]  q_b, q_c;
    wire [13:0]  d_b, d_c;
    wire [6:0]   o_b, o_c;
`define LANE(N, PIN, XS, XST, XD, S2, ST, D, Q, MD, O) \
    radlink_lane_v52 N (.clk(clk), .pins(PIN), .bist_here(1'b0), .s2_a(XS), .s2_b(s2_b), .s2_c(s2_c), .s2_out(S2), \
        .st_a(XST), .st_b(st_b), .st_c(st_c), .st_out(ST), .dis({dis_c, dis_b, XD}), .dis_out(D), \
        .rd_code(rd), .sc_code(sc), .mem_q(Q), .mem_d(MD), .tx_pins(tx), .pad_out(O));
    `LANE(u_b, pin_b, xs_b, x_b, xd_b, s2_b, st_b, dis_b, q_b, d_b, o_b)
    `LANE(u_c, pin_c, xs_c, x_c, xd_c, s2_c, st_c, dis_c, q_c, d_c, o_c)

    reg [2:0] n = 3'd0;
    reg [4:0] last;
    always @(posedge clk) begin
        last <= now;
        if (!(&n)) n <= n + 3'd1;
    end
    always @(*) begin
        if (n == 3'd0) assume (st_b == st_c && s2_b == s2_c);
        assume (((pin_b ^ now) & (pin_b ^ last)) == 5'd0);      // each lane catches the old value or the new one
        assume (((pin_c ^ now) & (pin_c ^ last)) == 5'd0);
    end
    // The framer: 42 registers that decide what goes out
    always @(posedge clk) if (n > 3'd2) assert (st_b[77:36] == st_c[77:36]);
endmodule
`default_nettype wire
