// RadLink-130 - Inyector ASM + Serializador con interruptor TMR (0 = normal, 1 = endurecido)
module asm_framer_tmr #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    input  wire       bit_ready,
    output wire       ready_out,
    output wire       bit_valid,
    output wire       bit_out,
    output wire       is_asm,
    output wire       payload_start,
    output wire       seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire rdy_a, rdy_b, rdy_c;
            wire vld_a, vld_b, vld_c;
            wire bit_a, bit_b, bit_c;
            wire asm_a, asm_b, asm_c;
            wire ps_a,  ps_b,  ps_c;
            wire seu_rdy, seu_vld, seu_bit, seu_asm, seu_ps;

            (* keep_hierarchy *)
            asm_framer u_lane_a (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .ready_out(rdy_a), .bit_valid(vld_a), .bit_out(bit_a),
                .is_asm(asm_a), .payload_start(ps_a)
            );

            (* keep_hierarchy *)
            asm_framer u_lane_b (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .ready_out(rdy_b), .bit_valid(vld_b), .bit_out(bit_b),
                .is_asm(asm_b), .payload_start(ps_b)
            );

            (* keep_hierarchy *)
            asm_framer u_lane_c (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .ready_out(rdy_c), .bit_valid(vld_c), .bit_out(bit_c),
                .is_asm(asm_c), .payload_start(ps_c)
            );

            tmr_voter u_vote_rdy (.a(rdy_a), .b(rdy_b), .c(rdy_c), .y(ready_out),     .seu_err(seu_rdy));
            tmr_voter u_vote_vld (.a(vld_a), .b(vld_b), .c(vld_c), .y(bit_valid),     .seu_err(seu_vld));
            tmr_voter u_vote_bit (.a(bit_a), .b(bit_b), .c(bit_c), .y(bit_out),       .seu_err(seu_bit));
            tmr_voter u_vote_asm (.a(asm_a), .b(asm_b), .c(asm_c), .y(is_asm),        .seu_err(seu_asm));
            tmr_voter u_vote_ps  (.a(ps_a),  .b(ps_b),  .c(ps_c),  .y(payload_start), .seu_err(seu_ps));

            assign seu_detected = seu_rdy | seu_vld | seu_bit | seu_asm | seu_ps;
        end else begin : gen_single
            asm_framer u_single (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .ready_out(ready_out), .bit_valid(bit_valid), .bit_out(bit_out),
                .is_asm(is_asm), .payload_start(payload_start)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule