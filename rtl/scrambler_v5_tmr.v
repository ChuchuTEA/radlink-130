`default_nettype none

// RadLink-130 v5.0 - Aleatorizador CCSDS 131.0-B con SH-TMR y votador local
(* keep_hierarchy *)
module scrambler_sh_v5 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [7:0] st_a,
    input  wire [7:0] st_b,
    input  wire [7:0] st_c,
    output reg  [7:0] lfsr,
    output reg        valid_out,
    output reg        data_out,
    output wire       local_seu
);
    wire [7:0] voted_lfsr;

    tmr_voter_v5 #(.WIDTH(8)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_lfsr),
        .seu_err (local_seu)
    );

    wire [7:0] lfsr_cur = frame_start ? 8'hFF : voted_lfsr;
    wire       fb       = lfsr_cur[7] ^ lfsr_cur[4] ^ lfsr_cur[2] ^ lfsr_cur[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            lfsr      <= 8'hFF;
            valid_out <= 1'b0;
            data_out  <= 1'b0;
        end else if (valid_in) begin
            data_out  <= data_in ^ lfsr_cur[7];
            lfsr      <= {lfsr_cur[6:0], fb};
            valid_out <= 1'b1;
        end else begin
            valid_out <= 1'b0;
            if (frame_start)
                lfsr <= 8'hFF;
            else
                lfsr <= voted_lfsr; // Autocuracion en 1 ciclo en idle
        end
    end
endmodule

module scrambler_v5_tmr #(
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
            wire [7:0] lf_a, lf_b, lf_c;
            wire       v_a,  v_b,  v_c;
            wire       d_a,  d_b,  d_c;
            wire       ls_a, ls_b, ls_c;
            wire [1:0] out_y;
            wire       out_seu;

            (* keep_hierarchy *)
            scrambler_sh_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(lf_a), .st_b(lf_b), .st_c(lf_c),
                .lfsr(lf_a), .valid_out(v_a), .data_out(d_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            scrambler_sh_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(lf_a), .st_b(lf_b), .st_c(lf_c),
                .lfsr(lf_b), .valid_out(v_b), .data_out(d_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            scrambler_sh_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(lf_a), .st_b(lf_b), .st_c(lf_c),
                .lfsr(lf_c), .valid_out(v_c), .data_out(d_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(2)) u_out_vote (
                .a({v_a, d_a}), .b({v_b, d_b}), .c({v_c, d_c}),
                .y(out_y), .seu_err(out_seu)
            );

            assign {valid_out, data_out} = out_y;
            assign seu_detected = ls_a | ls_b | ls_c | out_seu;
        end else begin : gen_single
            wire [7:0] lf_s;
            wire       ls_unused;

            scrambler_sh_v5 u_single (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(lf_s), .st_b(lf_s), .st_c(lf_s),
                .lfsr(lf_s), .valid_out(valid_out), .data_out(data_out), .local_seu(ls_unused)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire
