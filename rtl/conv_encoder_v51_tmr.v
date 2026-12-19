`default_nettype none

// RadLink-130 v5.1 - Codificador convolucional CCSDS (K=7, tasa 1/2, G2 invertido)
// Los simbolos c1/c2 se mantienen estables durante todo el periodo de bit y pasan por el voto
// en cada ciclo. En v5.0 quedaban fuera del voto y un golpe en reposo no se reparaba.
(* keep_hierarchy *)
module conv_encoder_core_v51 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [8:0] st_a,
    input  wire [8:0] st_b,
    input  wire [8:0] st_c,
    output wire [8:0] st_out
);
    reg [5:0] shift_reg;
    reg       valid_out;
    reg       c1_out;
    reg       c2_out;

    assign st_out = {shift_reg, valid_out, c1_out, c2_out};

    wire [8:0] v_st;
    tmr_maj_v51 #(.WIDTH(9)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_st));

    wire [5:0] sr = v_st[8:3];
    wire unused_ok = &{1'b0, v_st[2]};

    always @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 6'b000000;
            valid_out <= 1'b0;
            c1_out    <= 1'b0;
            c2_out    <= 1'b0;
        end else begin
            valid_out <= valid_in;
            shift_reg <= valid_in ? {sr[4:0], data_in} : sr;
            c1_out    <= valid_in ?  (data_in ^ sr[0] ^ sr[1] ^ sr[2] ^ sr[5]) : v_st[1];
            c2_out    <= valid_in ? ~(data_in ^ sr[1] ^ sr[2] ^ sr[4] ^ sr[5]) : v_st[0];
        end
    end
endmodule

module conv_encoder_v51_tmr #(
    parameter integer TMR = 1
) (
    input  wire clk,
    input  wire rst_n_a,
    input  wire rst_n_b,
    input  wire rst_n_c,
    input  wire valid_in,
    input  wire data_in,
    output wire valid_out,
    output wire c1_out,
    output wire c2_out,
    output wire seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [8:0] st_a, st_b, st_c;

            (* keep_hierarchy *)
            conv_encoder_core_v51 u_lane_a (
                .clk(clk), .rst_n(rst_n_a), .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a)
            );
            (* keep_hierarchy *)
            conv_encoder_core_v51 u_lane_b (
                .clk(clk), .rst_n(rst_n_b), .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b)
            );
            (* keep_hierarchy *)
            conv_encoder_core_v51 u_lane_c (
                .clk(clk), .rst_n(rst_n_c), .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c)
            );

            tmr_maj_v51 #(.WIDTH(3)) u_out_vote (
                .a(st_a[2:0]), .b(st_b[2:0]), .c(st_c[2:0]), .y({valid_out, c1_out, c2_out})
            );
            tmr_cmp_v51 #(.WIDTH(9)) u_cmp (.a(st_a), .b(st_b), .c(st_c), .err(seu_detected));
        end else begin : gen_single
            wire [8:0] st_s;
            wire       unused_rst = rst_n_b & rst_n_c;

            conv_encoder_core_v51 u_single (
                .clk(clk), .rst_n(rst_n_a), .valid_in(valid_in), .data_in(data_in),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s)
            );
            assign {valid_out, c1_out, c2_out} = st_s[2:0];
            assign seu_detected = 1'b0 & unused_rst;
        end
    endgenerate
endmodule

`default_nettype wire
