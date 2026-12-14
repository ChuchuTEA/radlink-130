// RadLink-130 - Top-Level: Transmisor de Telemetria CCSDS 131.0-B endurecido con TMR
// Flujo: Byte -> ASM (0x1ACFFC1D) -> Aleatorizador (solo payload) -> Convolucional (7, 1/2)
// Incluye votacion inter-etapa y contador saturante de eventos SEU (8 bits)

module bit_pipe (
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

module radlink_top #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    input  wire       seu_clear,
    output wire       ready_out,
    output wire       tx_valid,
    output wire       tx_c1,
    output wire       tx_c2,
    output wire       seu_detected,
    output reg  [7:0] seu_count
);
    // Etapa 1: Inyector ASM + Serializador
    wire asm_bit_valid, asm_bit_out, asm_is_asm, asm_payload_start;
    wire seu_framer;

    asm_framer_tmr #(.TMR(TMR)) u_framer (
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

    // Etapa 2A: Bypass de 1 ciclo para los bits del ASM (alineado con el scrambler)
    wire pipe_vin = asm_bit_valid & asm_is_asm;
    wire pipe_valid, pipe_data, seu_pipe;

    generate
        if (TMR == 1) begin : gen_pipe_tmr
            wire pv_a, pv_b, pv_c;
            wire pd_a, pd_b, pd_c;
            wire sp_v, sp_d;

            (* keep_hierarchy *)
            bit_pipe u_pipe_a (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_a), .data_out(pd_a));
            (* keep_hierarchy *)
            bit_pipe u_pipe_b (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_b), .data_out(pd_b));
            (* keep_hierarchy *)
            bit_pipe u_pipe_c (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pv_c), .data_out(pd_c));

            tmr_voter u_vote_pv (.a(pv_a), .b(pv_b), .c(pv_c), .y(pipe_valid), .seu_err(sp_v));
            tmr_voter u_vote_pd (.a(pd_a), .b(pd_b), .c(pd_c), .y(pipe_data),  .seu_err(sp_d));

            assign seu_pipe = sp_v | sp_d;
        end else begin : gen_pipe_single
            bit_pipe u_pipe_s (.clk(clk), .rst_n(rst_n), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pipe_valid), .data_out(pipe_data));
            assign seu_pipe = 1'b0;
        end
    endgenerate

    // Etapa 2B: Aleatorizador CCSDS (solo procesa payload)
    wire scr_vin = asm_bit_valid & ~asm_is_asm;
    wire scr_valid, scr_data, seu_scr;

    scrambler_tmr #(.TMR(TMR)) u_scrambler (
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

    // Etapa 3: Codificador Convolucional CCSDS (K=7, tasa 1/2)
    wire seu_conv;

    conv_encoder_tmr #(.TMR(TMR)) u_conv (
        .clk          (clk),
        .rst_n        (rst_n),
        .valid_in     (conv_vin),
        .data_in      (conv_din),
        .valid_out    (tx_valid),
        .c1_out       (tx_c1),
        .c2_out       (tx_c2),
        .seu_detected (seu_conv)
    );

    // Telemetria de salud de radiacion
    assign seu_detected = seu_framer | seu_pipe | seu_scr | seu_conv;

    always @(posedge clk) begin
        if (!rst_n || seu_clear) begin
            seu_count <= 8'd0;
        end else if (seu_detected && (seu_count != 8'hFF)) begin
            seu_count <= seu_count + 8'd1;
        end
    end
endmodule