`default_nettype none

// RadLink-130 v5.0 - Codificador Convolucional CCSDS (K=7, tasa 1/2) con SH-TMR y votador local
(* keep_hierarchy *)
module conv_encoder_sh_v5 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [5:0] st_a,
    input  wire [5:0] st_b,
    input  wire [5:0] st_c,
    output reg  [5:0] shift_reg,
    output reg        valid_out,
    output reg        c1_out,
    output reg        c2_out,
    output wire       local_seu
);
    wire [5:0] voted_sr;

    tmr_voter_v5 #(.WIDTH(6)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_sr),
        .seu_err (local_seu)
    );

    wire c1_next = data_in ^ voted_sr[0] ^ voted_sr[1] ^ voted_sr[2] ^ voted_sr[5];
    wire c2_next = ~(data_in ^ voted_sr[1] ^ voted_sr[2] ^ voted_sr[4] ^ voted_sr[5]);

    always @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 6'b000000;
            valid_out <= 1'b0;
            c1_out    <= 1'b0;
            c2_out    <= 1'b0;
        end else if (valid_in) begin
            shift_reg <= {voted_sr[4:0], data_in};
            c1_out    <= c1_next;
            c2_out    <= c2_next;
            valid_out <= 1'b1;
        end else begin
            // Autocuracion en 1 ciclo del registro de desplazamiento en idle
            shift_reg <= voted_sr;
            valid_out <= 1'b0;
        end
    end
endmodule

module conv_encoder_v5_tmr #(
    parameter integer TMR = 1
) (
    input  wire clk,
    input  wire rst_n,
    input  wire valid_in,
    input  wire data_in,
    output wire valid_out,
    output wire c1_out,
    output wire c2_out,
    output wire seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [5:0] sr_a, sr_b, sr_c;
            wire       v_a,  v_b,  v_c;
            wire       c1_a, c1_b, c1_c;
            wire       c2_a, c2_b, c2_c;
            wire       ls_a, ls_b, ls_c;
            wire [2:0] out_y;
            wire       out_seu;

            (* keep_hierarchy *)
            conv_encoder_sh_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .st_a(sr_a), .st_b(sr_b), .st_c(sr_c),
                .shift_reg(sr_a), .valid_out(v_a), .c1_out(c1_a), .c2_out(c2_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            conv_encoder_sh_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .st_a(sr_a), .st_b(sr_b), .st_c(sr_c),
                .shift_reg(sr_b), .valid_out(v_b), .c1_out(c1_b), .c2_out(c2_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            conv_encoder_sh_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .st_a(sr_a), .st_b(sr_b), .st_c(sr_c),
                .shift_reg(sr_c), .valid_out(v_c), .c1_out(c1_c), .c2_out(c2_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(3)) u_out_vote (
                .a({v_a, c1_a, c2_a}),
                .b({v_b, c1_b, c2_b}),
                .c({v_c, c1_c, c2_c}),
                .y(out_y),
                .seu_err(out_seu)
            );

            assign {valid_out, c1_out, c2_out} = out_y;
            assign seu_detected = ls_a | ls_b | ls_c | out_seu;
        end else begin : gen_single
            wire [5:0] sr_s;
            wire       ls_unused;

            conv_encoder_sh_v5 u_single (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .st_a(sr_s), .st_b(sr_s), .st_c(sr_s),
                .shift_reg(sr_s), .valid_out(valid_out), .c1_out(c1_out), .c2_out(c2_out),
                .local_seu(ls_unused)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire
