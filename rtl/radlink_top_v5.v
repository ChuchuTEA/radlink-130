`default_nettype none

// RadLink-130 v5.0 - Bypass de 1 ciclo para bits ASM (alineacion con scrambler)
(* keep_hierarchy *)
module bit_pipe_v5 (
    input  wire clk,
    input  wire rst_n,
    input  wire valid_in,
    input  wire data_in,
    output reg  valid_out,
    output reg  data_out
);
    always @(posedge clk) begin
        if (!rst_n) begin
            valid_out <= 1'b0;
            data_out  <= 1'b0;
        end else begin
            valid_out <= valid_in;
            data_out  <= data_in;
        end
    end
endmodule

// RadLink-130 v5.0 - Cadena TX CCSDS 131.0-B con Full SH-TMR y votadores locales
// Elimina el registro seu_count sin TMR de v1-v4 (0 Lint warnings).
module radlink_top_v5 #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    output wire       ready_out,
    output wire       tx_valid,
    output wire       tx_c1,
    output wire       tx_c2,
    output wire       seu_detected
);
    // Etapa 1: Inyector ASM + Serializador SH-TMR
    wire asm_bit_valid, asm_bit_out, asm_is_asm, asm_payload_start;
    wire seu_framer;

    asm_framer_v5_tmr #(.TMR(TMR)) u_framer (
        .clk           (clk),
        .rst_n         (rst_n),
        .frame_start   (frame_start),
        .valid_in      (valid_in),
        .data_in       (data_in),
        .bit_ready     (1'b1),
        .ready_out     (ready_out),
        .bit_valid     (asm_bit_valid),
        .bit_out       (asm_bit_out),
        .is_asm        (asm_is_asm),
        .payload_start (asm_payload_start),
        .seu_detected  (seu_framer)
    );

    // Etapa 2A: Bypass de 1 ciclo para los bits del ASM (alineado con scrambler)
    // Conserva nombres u_pipe_a/b/c (capturados por pnr/tmr_regions_v5.tcl)
    wire pipe_vin = asm_bit_valid & asm_is_asm;
    wire pipe_valid, pipe_data, seu_pipe;

    generate
        if (TMR == 1) begin : gen_pipe_tmr
            wire       pv_a, pv_b, pv_c;
            wire       pd_a, pd_b, pd_c;
            wire [1:0] pipe_y;

            (* keep_hierarchy *)
            bit_pipe_v5 u_pipe_a (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_a), .data_out(pd_a));
            (* keep_hierarchy *)
            bit_pipe_v5 u_pipe_b (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_b), .data_out(pd_b));
            (* keep_hierarchy *)
            bit_pipe_v5 u_pipe_c (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_c), .data_out(pd_c));

            tmr_voter_v5 #(.WIDTH(2)) u_vote_pipe (
                .a({pv_a, pd_a}), .b({pv_b, pd_b}), .c({pv_c, pd_c}),
                .y(pipe_y), .seu_err(seu_pipe)
            );

            assign {pipe_valid, pipe_data} = pipe_y;
        end else begin : gen_pipe_single
            bit_pipe_v5 u_pipe_s (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pipe_valid), .data_out(pipe_data));
            assign seu_pipe = 1'b0;
        end
    endgenerate

    // Etapa 2B: Aleatorizador CCSDS SH-TMR (solo payload)
    wire scr_vin = asm_bit_valid & ~asm_is_asm;
    wire scr_valid, scr_data, seu_scr;

    scrambler_v5_tmr #(.TMR(TMR)) u_scrambler (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_start  (asm_payload_start),
        .valid_in     (scr_vin),
        .data_in      (asm_bit_out),
        .valid_out    (scr_valid),
        .data_out     (scr_data),
        .seu_detected (seu_scr)
    );

    // Union de flujo: ASM sin aleatorizar + Payload aleatorizado
    wire conv_vin = pipe_valid | scr_valid;
    wire conv_din = pipe_valid ? pipe_data : scr_data;

    // Etapa 3: Codificador Convolucional CCSDS (K=7, tasa 1/2) SH-TMR
    wire seu_conv;

    conv_encoder_v5_tmr #(.TMR(TMR)) u_conv (
        .clk          (clk),
        .rst_n        (rst_n),
        .valid_in     (conv_vin),
        .data_in      (conv_din),
        .valid_out    (tx_valid),
        .c1_out       (tx_c1),
        .c2_out       (tx_c2),
        .seu_detected (seu_conv)
    );

    assign seu_detected = seu_framer | seu_pipe | seu_scr | seu_conv;
endmodule

`default_nettype wire
