`default_nettype none

// RadLink-130 v5.2 - Inyector ASM (0x1ACFFC1D) + serializador con divisor de velocidad
// Un bloque por rama. Suma a la v5.1 la marca de trama danada: acompana al byte desde la FIFO, asi el
// aviso cae en la trama que corresponde aunque la siguiente ya este entrando. Danada quiere decir: palabra que el
// codigo no pudo corregir, o corte por falta de datos. Si el dano toca la marca de comienzo, la cuenta de tramas
// enviadas deja de ser exacta. Los bytes perdidos por desborde se avisan aparte, con 0x0E.
module asm_framer_core_v52 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_start,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    input  wire [7:0]  bit_div,
    input  wire        data_bad,        // el byte sale de una palabra que no se pudo corregir
    input  wire [41:0] v_st,          // estado votado
    output wire [41:0] st_out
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
    reg       nxt_bad;
    reg       new_frame;
    reg       bad_frame;

    assign st_out = {
        nxt_bad, new_frame, bad_frame,
        bit_cnt, div_cnt, byte_reg, nxt_byte, nxt_fs, first_payload,
        state, nxt_valid, bit_valid, bit_out, is_asm, payload_start, underrun
    };


    wire [4:0] v_bit_cnt;
    wire [7:0] v_div_cnt, v_byte_reg, v_nxt_byte;
    wire [1:0] v_state;
    wire       v_nxt_fs, v_first_payload, v_nxt_valid;
    wire       v_nxt_bad, v_new_frame, v_bad_frame;
    wire       v_bit_valid, v_bit_out, v_is_asm, v_payload_start, v_underrun;

    assign {
        v_nxt_bad, v_new_frame, v_bad_frame,
        v_bit_cnt, v_div_cnt, v_byte_reg, v_nxt_byte, v_nxt_fs, v_first_payload,
        v_state, v_nxt_valid, v_bit_valid, v_bit_out, v_is_asm, v_payload_start, v_underrun
    } = v_st;

    wire unused_ok = &{1'b0, v_new_frame, v_bad_frame, v_bit_valid, v_payload_start, v_underrun};

    wire       tick     = (v_div_cnt == 8'd0);
    wire [4:0] asm_idx  = 5'd31 - v_bit_cnt;
    wire [2:0] byte_idx = 3'd7  - v_bit_cnt[2:0];
    wire       asm_last = (v_bit_cnt == 5'd31);
    wire       dat_last = (v_bit_cnt[2:0] == 3'd7);

    // El byte en espera pasa a salida al terminar el ultimo bit, o apenas llega si no hay nada saliendo
    wire load_nxt = v_nxt_valid &&
                    ((v_state == S_IDLE) || ((v_state == S_DATA) && tick && dat_last));

    wire cut = !v_nxt_fs && (v_state == S_IDLE) && tick;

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
            nxt_bad       <= 1'b0;
            new_frame     <= 1'b0;
            bad_frame     <= 1'b0;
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
            nxt_bad       <= v_nxt_bad;
            new_frame     <= 1'b0;
            bad_frame     <= 1'b0;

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

                // Puede avisar varias veces en la misma trama: radlink_lane_v52 la cuenta una sola
                new_frame <= v_nxt_fs;
                bad_frame <= v_nxt_bad || cut;
            end

            // Entrada desde la FIFO (solo cuando el registro de espera esta libre)
            if (valid_in && !v_nxt_valid) begin
                nxt_byte  <= data_in;
                nxt_fs    <= frame_start;
                nxt_valid <= 1'b1;
                nxt_bad   <= data_bad;
            end
        end
    end
endmodule

`default_nettype wire
