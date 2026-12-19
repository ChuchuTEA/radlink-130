`default_nettype none

// RadLink-130 v5.1 - Inyector ASM (0x1ACFFC1D) + serializador con divisor de velocidad
//
// Cambios respecto de v5.0:
//  - Registro de espera (nxt): el byte siguiente se toma mientras sale el actual, asi no queda
//    un ciclo muerto entre bytes.
//  - Divisor de velocidad: un bit cada (bit_div + 1) ciclos de clk. bit_div = 0 da un bit por ciclo.
//  - underrun: pulso cuando la trama se corto por falta de datos (llega un byte de continuacion
//    con la salida ya detenida).
//  - Todo el estado pasa por el voto en cada ciclo.
(* keep_hierarchy *)
module asm_framer_core_v51 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_start,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    input  wire [7:0]  bit_div,
    input  wire [38:0] st_a,
    input  wire [38:0] st_b,
    input  wire [38:0] st_c,
    output wire [38:0] st_out
);
    localparam [31:0] CCSDS_ASM = 32'h1ACFFC1D;

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_ASM  = 2'd1;
    localparam [1:0] S_DATA = 2'd2;

    reg [1:0] state;
    reg [4:0] bit_cnt;
    reg [7:0] div_cnt;
    reg [7:0] byte_reg;
    reg [7:0] nxt_byte;
    reg       nxt_fs;
    reg       first_payload;
    reg       nxt_valid;
    reg       bit_valid;
    reg       bit_out;
    reg       is_asm;
    reg       payload_start;
    reg       underrun;

    assign st_out = {
        bit_cnt, div_cnt, byte_reg, nxt_byte, nxt_fs, first_payload,
        state, nxt_valid, bit_valid, bit_out, is_asm, payload_start, underrun
    };

    wire [38:0] v_st;
    tmr_maj_v51 #(.WIDTH(39)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_st));

    wire [4:0] v_bit_cnt;
    wire [7:0] v_div_cnt, v_byte_reg, v_nxt_byte;
    wire [1:0] v_state;
    wire       v_nxt_fs, v_first_payload, v_nxt_valid;
    wire       v_bit_valid, v_bit_out, v_is_asm, v_payload_start, v_underrun;

    assign {
        v_bit_cnt, v_div_cnt, v_byte_reg, v_nxt_byte, v_nxt_fs, v_first_payload,
        v_state, v_nxt_valid, v_bit_valid, v_bit_out, v_is_asm, v_payload_start, v_underrun
    } = v_st;

    wire unused_ok = &{1'b0, v_bit_valid, v_payload_start, v_underrun};

    wire       tick     = (v_div_cnt == 8'd0);
    wire [4:0] asm_idx  = 5'd31 - v_bit_cnt;
    wire [2:0] byte_idx = 3'd7  - v_bit_cnt[2:0];
    wire       asm_last = (v_bit_cnt == 5'd31);
    wire       dat_last = (v_bit_cnt[2:0] == 3'd7);

    // El byte en espera pasa a salida al terminar el ultimo bit, o apenas llega si no hay nada saliendo
    wire load_nxt = v_nxt_valid &&
                    ((v_state == S_IDLE) || ((v_state == S_DATA) && tick && dat_last));

    always @(posedge clk) begin
        if (!rst_n) begin
            state         <= S_IDLE;
            bit_cnt       <= 5'd0;
            div_cnt       <= 8'd0;
            byte_reg      <= 8'd0;
            nxt_byte      <= 8'd0;
            nxt_fs        <= 1'b0;
            nxt_valid     <= 1'b0;
            first_payload <= 1'b0;
            bit_valid     <= 1'b0;
            bit_out       <= 1'b0;
            is_asm        <= 1'b0;
            payload_start <= 1'b0;
            underrun      <= 1'b0;
        end else begin
            state         <= v_state;
            bit_cnt       <= v_bit_cnt;
            div_cnt       <= tick ? 8'd0 : (v_div_cnt - 8'd1);
            byte_reg      <= v_byte_reg;
            nxt_byte      <= v_nxt_byte;
            nxt_fs        <= v_nxt_fs;
            nxt_valid     <= v_nxt_valid;
            first_payload <= v_first_payload;
            bit_valid     <= 1'b0;
            bit_out       <= v_bit_out;
            is_asm        <= v_is_asm;
            payload_start <= 1'b0;
            underrun      <= 1'b0;

            // Emision de bits
            if (tick && (v_state == S_ASM)) begin
                bit_valid <= 1'b1;
                bit_out   <= CCSDS_ASM[asm_idx];
                is_asm    <= 1'b1;
                div_cnt   <= bit_div;
                bit_cnt   <= v_bit_cnt + 5'd1;
                if (asm_last)
                    state <= S_DATA;
            end else if (tick && (v_state == S_DATA)) begin
                bit_valid     <= 1'b1;
                bit_out       <= v_byte_reg[byte_idx];
                is_asm        <= 1'b0;
                payload_start <= v_first_payload;
                first_payload <= 1'b0;
                div_cnt       <= bit_div;
                bit_cnt       <= v_bit_cnt + 5'd1;
                if (dat_last) begin
                    bit_cnt <= 5'd0;
                    state   <= S_IDLE;
                end
            end else if (v_state == 2'd3) begin
                state <= S_IDLE;
            end

            // Toma del byte en espera
            if (load_nxt) begin
                byte_reg  <= v_nxt_byte;
                nxt_valid <= 1'b0;
                bit_cnt   <= 5'd0;
                state     <= v_nxt_fs ? S_ASM : S_DATA;
                if (v_nxt_fs)
                    first_payload <= 1'b1;
                else
                    underrun <= (v_state == S_IDLE) && tick;
            end

            // Entrada desde la FIFO (solo cuando el registro de espera esta libre)
            if (valid_in && !v_nxt_valid) begin
                nxt_byte  <= data_in;
                nxt_fs    <= frame_start;
                nxt_valid <= 1'b1;
            end
        end
    end
endmodule

module asm_framer_v51_tmr #(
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
    output wire       bit_valid,
    output wire       bit_out,
    output wire       is_asm,
    output wire       payload_start,
    output wire       underrun,
    output wire       seu_detected
);
    wire [7:0] y;   // {state[1:0], nxt_valid, bit_valid, bit_out, is_asm, payload_start, underrun}

    generate
        if (TMR == 1) begin : gen_tmr
            wire [38:0] st_a, st_b, st_c;

            (* keep_hierarchy *)
            asm_framer_core_v51 u_lane_a (
                .clk(clk), .rst_n(rst_n_a), .frame_start(frame_start), .valid_in(valid_in),
                .data_in(data_in), .bit_div(bit_div),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a)
            );
            (* keep_hierarchy *)
            asm_framer_core_v51 u_lane_b (
                .clk(clk), .rst_n(rst_n_b), .frame_start(frame_start), .valid_in(valid_in),
                .data_in(data_in), .bit_div(bit_div),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b)
            );
            (* keep_hierarchy *)
            asm_framer_core_v51 u_lane_c (
                .clk(clk), .rst_n(rst_n_c), .frame_start(frame_start), .valid_in(valid_in),
                .data_in(data_in), .bit_div(bit_div),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c)
            );

            tmr_maj_v51 #(.WIDTH(8))  u_out_vote (.a(st_a[7:0]), .b(st_b[7:0]), .c(st_c[7:0]), .y(y));
            tmr_cmp_v51 #(.WIDTH(39)) u_cmp      (.a(st_a), .b(st_b), .c(st_c), .err(seu_detected));
        end else begin : gen_single
            wire [38:0] st_s;
            wire        unused_rst = rst_n_b & rst_n_c;

            asm_framer_core_v51 u_single (
                .clk(clk), .rst_n(rst_n_a), .frame_start(frame_start), .valid_in(valid_in),
                .data_in(data_in), .bit_div(bit_div),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s)
            );
            assign y            = st_s[7:0];
            assign seu_detected = 1'b0 & unused_rst;
        end
    endgenerate

    assign ready_out = !y[5];
    assign busy      = (y[7:6] != 2'd0) || y[5];
    assign {bit_valid, bit_out, is_asm, payload_start, underrun} = y[4:0];
endmodule

`default_nettype wire
