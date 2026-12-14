// RadLink-130 - Codificador CCSDS con interruptor TMR (0 = normal, 1 = endurecido)
module conv_encoder_tmr #(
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
            wire v_a, v_b, v_c;
            wire c1_a, c1_b, c1_c;
            wire c2_a, c2_b, c2_c;
            wire seu_v, seu_c1, seu_c2;

            (* keep_hierarchy *)
            conv_encoder u_lane_a (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_a), .c1_out(c1_a), .c2_out(c2_a)
            );

            (* keep_hierarchy *)
            conv_encoder u_lane_b (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_b), .c1_out(c1_b), .c2_out(c2_b)
            );

            (* keep_hierarchy *)
            conv_encoder u_lane_c (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_c), .c1_out(c1_c), .c2_out(c2_c)
            );

            tmr_voter u_vote_v  (.a(v_a),  .b(v_b),  .c(v_c),  .y(valid_out), .seu_err(seu_v));
            tmr_voter u_vote_c1 (.a(c1_a), .b(c1_b), .c(c1_c), .y(c1_out),    .seu_err(seu_c1));
            tmr_voter u_vote_c2 (.a(c2_a), .b(c2_b), .c(c2_c), .y(c2_out),    .seu_err(seu_c2));

            assign seu_detected = seu_v | seu_c1 | seu_c2;
        end else begin : gen_single
            conv_encoder u_single (
                .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
                .valid_out(valid_out), .c1_out(c1_out), .c2_out(c2_out)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule