`default_nettype none

// RadLink-130 v5.1 - Nucleo CRC-16-CCITT (FECF de CCSDS 132.0-B) con realimentacion votada
(* keep_hierarchy *)
module crc16_ccitt_core_v51 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    input  wire [15:0] st_a,
    input  wire [15:0] st_b,
    input  wire [15:0] st_c,
    output reg  [15:0] crc
);
    wire [15:0] v_crc;
    tmr_maj_v51 #(.WIDTH(16)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_crc));

    function [15:0] crc16_step_byte;
        input [15:0] crc_cur;
        input [7:0]  byte_in;
        integer i;
        reg [15:0] c;
        reg        fb;
        begin
            c = crc_cur;
            for (i = 7; i >= 0; i = i - 1) begin
                fb = c[15] ^ byte_in[i];
                c  = {c[14:0], 1'b0};
                if (fb)
                    c = c ^ 16'h1021;
            end
            crc16_step_byte = c;
        end
    endfunction

    always @(posedge clk) begin
        if (!rst_n || init)
            crc <= 16'hFFFF;
        else if (data_valid)
            crc <= crc16_step_byte(v_crc, data_in);
        else
            crc <= v_crc;
    end
endmodule

module crc16_ccitt_v51_tmr #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire        rst_n_a,
    input  wire        rst_n_b,
    input  wire        rst_n_c,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    output wire [15:0] crc_out,
    output wire        seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [15:0] st_a, st_b, st_c;

            (* keep_hierarchy *)
            crc16_ccitt_core_v51 u_lane_a (
                .clk(clk), .rst_n(rst_n_a), .init(init), .data_valid(data_valid),
                .data_in(data_in), .st_a(st_a), .st_b(st_b), .st_c(st_c), .crc(st_a)
            );
            (* keep_hierarchy *)
            crc16_ccitt_core_v51 u_lane_b (
                .clk(clk), .rst_n(rst_n_b), .init(init), .data_valid(data_valid),
                .data_in(data_in), .st_a(st_a), .st_b(st_b), .st_c(st_c), .crc(st_b)
            );
            (* keep_hierarchy *)
            crc16_ccitt_core_v51 u_lane_c (
                .clk(clk), .rst_n(rst_n_c), .init(init), .data_valid(data_valid),
                .data_in(data_in), .st_a(st_a), .st_b(st_b), .st_c(st_c), .crc(st_c)
            );

            tmr_maj_v51 #(.WIDTH(16)) u_out_vote (.a(st_a), .b(st_b), .c(st_c), .y(crc_out));
            tmr_cmp_v51 #(.WIDTH(16)) u_cmp      (.a(st_a), .b(st_b), .c(st_c), .err(seu_detected));
        end else begin : gen_single
            wire [15:0] st_s;
            wire        unused_rst = rst_n_b & rst_n_c;

            crc16_ccitt_core_v51 u_single (
                .clk(clk), .rst_n(rst_n_a), .init(init), .data_valid(data_valid),
                .data_in(data_in), .st_a(st_s), .st_b(st_s), .st_c(st_s), .crc(st_s)
            );
            assign crc_out      = st_s;
            assign seu_detected = 1'b0 & unused_rst;
        end
    endgenerate
endmodule

`default_nettype wire
