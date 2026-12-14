// RadLink-130 - Aleatorizador CCSDS con interruptor TMR (0 = normal, 1 = endurecido)
module scrambler_tmr #(
    parameter integer TMR = 1
) (
    input  wire clk,
    input  wire rst_n,
    input  wire frame_start,
    input  wire valid_in,
    input  wire data_in,
    output wire valid_out,
    output wire data_out,
    output wire seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire v_a, v_b, v_c;
            wire d_a, d_b, d_c;
            wire seu_v, seu_d;

            (* keep_hierarchy *)
            scrambler u_lane_a (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_a), .data_out(d_a)
            );

            (* keep_hierarchy *)
            scrambler u_lane_b (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_b), .data_out(d_b)
            );

            (* keep_hierarchy *)
            scrambler u_lane_c (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .valid_out(v_c), .data_out(d_c)
            );

            tmr_voter u_vote_v (.a(v_a), .b(v_b), .c(v_c), .y(valid_out), .seu_err(seu_v));
            tmr_voter u_vote_d (.a(d_a), .b(d_b), .c(d_c), .y(data_out),  .seu_err(seu_d));

            assign seu_detected = seu_v | seu_d;
        end else begin : gen_single
            scrambler u_single (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .valid_out(valid_out), .data_out(data_out)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule