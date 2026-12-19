`default_nettype none

// RadLink-130 v5.1 - Registro de 1 ciclo para los bits del ASM (alineado con el aleatorizador)
(* keep_hierarchy *)
module bit_pipe_v51 (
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

// RadLink-130 v5.1 - Cadena TX CCSDS 131.0-B: ASM + aleatorizador + convolucional K=7 tasa 1/2
module radlink_top_v51 #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n_a,
    input  wire       rst_n_b,
    input  wire       rst_n_c,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    input  wire [7:0] bit_div,
    output wire       ready_out,
    output wire       busy,
    output wire       underrun,
    output wire       tx_valid,
    output wire       tx_c1,
    output wire       tx_c2,
    output wire       seu_detected
);
    wire asm_bit_valid, asm_bit_out, asm_is_asm, asm_payload_start;
    wire framer_busy;
    wire seu_framer, seu_pipe, seu_scr, seu_conv;

    asm_framer_v51_tmr #(.TMR(TMR)) u_framer (
        .clk(clk), .rst_n_a(rst_n_a), .rst_n_b(rst_n_b), .rst_n_c(rst_n_c),
        .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in), .bit_div(bit_div),
        .ready_out(ready_out), .busy(framer_busy),
        .bit_valid(asm_bit_valid), .bit_out(asm_bit_out), .is_asm(asm_is_asm),
        .payload_start(asm_payload_start), .underrun(underrun), .seu_detected(seu_framer)
    );

    wire pipe_vin = asm_bit_valid & asm_is_asm;
    wire pipe_valid, pipe_data;

    generate
        if (TMR == 1) begin : gen_pipe_tmr
            wire [1:0] p_a, p_b, p_c;

            (* keep_hierarchy *)
            bit_pipe_v51 u_pipe_a (.clk(clk), .rst_n(rst_n_a), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(p_a[1]), .data_out(p_a[0]));
            (* keep_hierarchy *)
            bit_pipe_v51 u_pipe_b (.clk(clk), .rst_n(rst_n_b), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(p_b[1]), .data_out(p_b[0]));
            (* keep_hierarchy *)
            bit_pipe_v51 u_pipe_c (.clk(clk), .rst_n(rst_n_c), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(p_c[1]), .data_out(p_c[0]));

            tmr_maj_v51 #(.WIDTH(2)) u_vote_pipe (.a(p_a), .b(p_b), .c(p_c), .y({pipe_valid, pipe_data}));
            tmr_cmp_v51 #(.WIDTH(2)) u_cmp_pipe  (.a(p_a), .b(p_b), .c(p_c), .err(seu_pipe));
        end else begin : gen_pipe_single
            bit_pipe_v51 u_pipe_s (.clk(clk), .rst_n(rst_n_a), .valid_in(pipe_vin), .data_in(asm_bit_out), .valid_out(pipe_valid), .data_out(pipe_data));
            assign seu_pipe = 1'b0;
        end
    endgenerate

    wire scr_vin = asm_bit_valid & ~asm_is_asm;
    wire scr_valid, scr_data;

    scrambler_v51_tmr #(.TMR(TMR)) u_scrambler (
        .clk(clk), .rst_n_a(rst_n_a), .rst_n_b(rst_n_b), .rst_n_c(rst_n_c),
        .frame_start(asm_payload_start), .valid_in(scr_vin), .data_in(asm_bit_out),
        .valid_out(scr_valid), .data_out(scr_data), .seu_detected(seu_scr)
    );

    wire conv_vin = pipe_valid | scr_valid;
    wire conv_din = pipe_valid ? pipe_data : scr_data;

    conv_encoder_v51_tmr #(.TMR(TMR)) u_conv (
        .clk(clk), .rst_n_a(rst_n_a), .rst_n_b(rst_n_b), .rst_n_c(rst_n_c),
        .valid_in(conv_vin), .data_in(conv_din),
        .valid_out(tx_valid), .c1_out(tx_c1), .c2_out(tx_c2), .seu_detected(seu_conv)
    );

    // En alto hasta que sale el ultimo simbolo, no solo hasta el ultimo bit del framer
    assign busy = framer_busy | asm_bit_valid | conv_vin | tx_valid;

    assign seu_detected = seu_framer | seu_pipe | seu_scr | seu_conv;
endmodule

`default_nettype wire
