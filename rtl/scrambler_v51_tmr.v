`default_nettype none

// RadLink-130 v5.1 - Aleatorizador CCSDS 131.0-B, h(x) = x^8 + x^7 + x^5 + x^3 + 1
// Todo el estado (LFSR y salidas) pasa por el voto en cada ciclo.
// En v5.0 data_out quedaba fuera del voto y un golpe en reposo no se reparaba.
(* keep_hierarchy *)
module scrambler_core_v51 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [9:0] st_a,
    input  wire [9:0] st_b,
    input  wire [9:0] st_c,
    output wire [9:0] st_out
);
    reg [7:0] lfsr;
    reg       valid_out;
    reg       data_out;

    assign st_out = {lfsr, valid_out, data_out};

    wire [9:0] v_st;
    tmr_maj_v51 #(.WIDTH(10)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_st));

    wire unused_ok = &{1'b0, v_st[1]};
    wire [7:0] lfsr_cur = frame_start ? 8'hFF : v_st[9:2];
    wire       fb       = lfsr_cur[7] ^ lfsr_cur[4] ^ lfsr_cur[2] ^ lfsr_cur[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            lfsr      <= 8'hFF;
            valid_out <= 1'b0;
            data_out  <= 1'b0;
        end else begin
            valid_out <= valid_in;
            lfsr      <= valid_in ? {lfsr_cur[6:0], fb}     : lfsr_cur;
            data_out  <= valid_in ? (data_in ^ lfsr_cur[7]) : v_st[0];
        end
    end
endmodule

module scrambler_v51_tmr #(
    parameter integer TMR = 1
) (
    input  wire clk,
    input  wire rst_n_a,
    input  wire rst_n_b,
    input  wire rst_n_c,
    input  wire frame_start,
    input  wire valid_in,
    input  wire data_in,
    output wire valid_out,
    output wire data_out,
    output wire seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [9:0] st_a, st_b, st_c;

            (* keep_hierarchy *)
            scrambler_core_v51 u_lane_a (
                .clk(clk), .rst_n(rst_n_a), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a)
            );
            (* keep_hierarchy *)
            scrambler_core_v51 u_lane_b (
                .clk(clk), .rst_n(rst_n_b), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b)
            );
            (* keep_hierarchy *)
            scrambler_core_v51 u_lane_c (
                .clk(clk), .rst_n(rst_n_c), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c)
            );

            tmr_maj_v51 #(.WIDTH(2)) u_out_vote (
                .a(st_a[1:0]), .b(st_b[1:0]), .c(st_c[1:0]), .y({valid_out, data_out})
            );
            tmr_cmp_v51 #(.WIDTH(10)) u_cmp (.a(st_a), .b(st_b), .c(st_c), .err(seu_detected));
        end else begin : gen_single
            wire [9:0] st_s;
            wire       unused_rst = rst_n_b & rst_n_c;

            scrambler_core_v51 u_single (
                .clk(clk), .rst_n(rst_n_a), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s)
            );
            assign {valid_out, data_out} = st_s[1:0];
            assign seu_detected = 1'b0 & unused_rst;
        end
    endgenerate
endmodule

`default_nettype wire
