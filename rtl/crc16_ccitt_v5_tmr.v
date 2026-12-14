`default_nettype none

// RadLink-130 v5.0 - Nucleo CRC-16-CCITT (CCSDS 132.0-B FECF) con SH-TMR y votador local
(* keep_hierarchy *)
module crc16_ccitt_sh_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    input  wire [15:0] st_a,
    input  wire [15:0] st_b,
    input  wire [15:0] st_c,
    output reg  [15:0] crc_out,
    output wire        local_seu
);
    wire [15:0] voted_crc;

    tmr_voter_v5 #(.WIDTH(16)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_crc),
        .seu_err (local_seu)
    );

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

    wire [15:0] crc_next = crc16_step_byte(voted_crc, data_in);

    always @(posedge clk) begin
        if (!rst_n) begin
            crc_out <= 16'hFFFF;
        end else if (init) begin
            crc_out <= 16'hFFFF;
        end else if (data_valid) begin
            crc_out <= crc_next;
        end else begin
            // Autocuracion en 1 ciclo incluso en idle
            crc_out <= voted_crc;
        end
    end
endmodule

module crc16_ccitt_v5_tmr #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    output wire [15:0] crc_out,
    output wire        seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [15:0] crc_a, crc_b, crc_c;
            wire        seu_a, seu_b, seu_c;
            wire        seu_v_err;

            (* keep_hierarchy *)
            crc16_ccitt_sh_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .init(init),
                .data_valid(data_valid), .data_in(data_in),
                .st_a(crc_a), .st_b(crc_b), .st_c(crc_c),
                .crc_out(crc_a), .local_seu(seu_a)
            );

            (* keep_hierarchy *)
            crc16_ccitt_sh_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .init(init),
                .data_valid(data_valid), .data_in(data_in),
                .st_a(crc_a), .st_b(crc_b), .st_c(crc_c),
                .crc_out(crc_b), .local_seu(seu_b)
            );

            (* keep_hierarchy *)
            crc16_ccitt_sh_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .init(init),
                .data_valid(data_valid), .data_in(data_in),
                .st_a(crc_a), .st_b(crc_b), .st_c(crc_c),
                .crc_out(crc_c), .local_seu(seu_c)
            );

            tmr_voter_v5 #(.WIDTH(16)) u_out_vote (
                .a(crc_a), .b(crc_b), .c(crc_c),
                .y(crc_out), .seu_err(seu_v_err)
            );

            assign seu_detected = seu_a | seu_b | seu_c | seu_v_err;
        end else begin : gen_single
            wire [15:0] crc_s;
            wire        seu_unused;

            crc16_ccitt_sh_v5 u_single (
                .clk(clk), .rst_n(rst_n), .init(init),
                .data_valid(data_valid), .data_in(data_in),
                .st_a(crc_s), .st_b(crc_s), .st_c(crc_s),
                .crc_out(crc_s), .local_seu(seu_unused)
            );

            assign crc_out      = crc_s;
            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire
