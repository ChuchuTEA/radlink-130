`default_nettype none

// RadLink-130 v5.0 - Inyector ASM (0x1ACFFC1D) + Serializador con SH-TMR y votador local
(* keep_hierarchy *)
module asm_framer_sh_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_start,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    input  wire        bit_ready,
    input  wire [16:0] st_a,
    input  wire [16:0] st_b,
    input  wire [16:0] st_c,
    output wire [16:0] st_out,
    output wire        ready_out,
    output reg         bit_valid,
    output reg         bit_out,
    output reg         is_asm,
    output reg         payload_start,
    output wire        local_seu
);
    localparam [31:0] CCSDS_ASM = 32'h1ACFFC1D;

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_ASM  = 2'd1;
    localparam [1:0] S_DATA = 2'd2;

    reg [1:0] state;
    reg [4:0] bit_cnt;
    reg [7:0] byte_reg;
    reg       buf_valid;
    reg       first_payload_bit;

    assign st_out = {state, bit_cnt, byte_reg, buf_valid, first_payload_bit};

    wire [16:0] voted_st;
    tmr_voter_v5 #(.WIDTH(17)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_st),
        .seu_err (local_seu)
    );

    wire [1:0] v_state             = voted_st[16:15];
    wire [4:0] v_bit_cnt           = voted_st[14:10];
    wire [7:0] v_byte_reg          = voted_st[9:2];
    wire       v_buf_valid         = voted_st[1];
    wire       v_first_payload_bit = voted_st[0];

    wire [4:0] asm_idx  = 5'd31 - v_bit_cnt;
    wire [2:0] byte_idx = 3'd7  - v_bit_cnt[2:0];

    // ready_out sale del registro local (votado en el wrapper) para evitar caminos combinacionales largos
    assign ready_out = (state == S_IDLE);

    always @(posedge clk) begin
        if (!rst_n) begin
            state             <= S_IDLE;
            bit_cnt           <= 5'd0;
            byte_reg          <= 8'd0;
            buf_valid         <= 1'b0;
            first_payload_bit <= 1'b1;
            bit_valid         <= 1'b0;
            bit_out           <= 1'b0;
            is_asm            <= 1'b0;
            payload_start     <= 1'b0;
        end else begin
            // Autocuracion por defecto desde el estado votado
            state             <= v_state;
            bit_cnt           <= v_bit_cnt;
            byte_reg          <= v_byte_reg;
            buf_valid         <= v_buf_valid;
            first_payload_bit <= v_first_payload_bit;

            case (v_state)
                S_IDLE: begin
                    bit_valid     <= 1'b0;
                    is_asm        <= 1'b0;
                    payload_start <= 1'b0;

                    if (frame_start) begin
                        state             <= S_ASM;
                        bit_cnt           <= 5'd0;
                        first_payload_bit <= 1'b1;
                        if (valid_in) begin
                            byte_reg  <= data_in;
                            buf_valid <= 1'b1;
                        end else begin
                            buf_valid <= 1'b0;
                        end
                    end else if (valid_in) begin
                        byte_reg <= data_in;
                        bit_cnt  <= 5'd0;
                        state    <= S_DATA;
                    end
                end

                S_ASM: begin
                    if (bit_ready) begin
                        bit_valid     <= 1'b1;
                        bit_out       <= CCSDS_ASM[asm_idx];
                        is_asm        <= 1'b1;
                        payload_start <= 1'b0;

                        if (v_bit_cnt == 5'd31) begin
                            bit_cnt <= 5'd0;
                            if (v_buf_valid) begin
                                state     <= S_DATA;
                                buf_valid <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            bit_cnt <= v_bit_cnt + 5'd1;
                        end
                    end else begin
                        bit_valid     <= 1'b0;
                        payload_start <= 1'b0;
                    end
                end

                S_DATA: begin
                    if (bit_ready) begin
                        bit_valid         <= 1'b1;
                        bit_out           <= v_byte_reg[byte_idx];
                        is_asm            <= 1'b0;
                        payload_start     <= v_first_payload_bit;
                        first_payload_bit <= 1'b0;

                        if (v_bit_cnt[2:0] == 3'd7) begin
                            bit_cnt <= 5'd0;
                            state   <= S_IDLE;
                        end else begin
                            bit_cnt <= v_bit_cnt + 5'd1;
                        end
                    end else begin
                        bit_valid     <= 1'b0;
                        payload_start <= 1'b0;
                    end
                end

                default: begin
                    state     <= S_IDLE;
                    bit_valid <= 1'b0;
                end
            endcase
        end
    end
endmodule

module asm_framer_v5_tmr #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    input  wire       bit_ready,
    output wire       ready_out,
    output wire       bit_valid,
    output wire       bit_out,
    output wire       is_asm,
    output wire       payload_start,
    output wire       seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [16:0] st_a, st_b, st_c;
            wire        rdy_a, rdy_b, rdy_c;
            wire        vld_a, vld_b, vld_c;
            wire        bit_a, bit_b, bit_c;
            wire        asm_a, asm_b, asm_c;
            wire        ps_a,  ps_b,  ps_c;
            wire        ls_a,  ls_b,  ls_c;
            wire [4:0]  out_y;
            wire        out_seu;

            (* keep_hierarchy *)
            asm_framer_sh_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a),
                .ready_out(rdy_a), .bit_valid(vld_a), .bit_out(bit_a),
                .is_asm(asm_a), .payload_start(ps_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            asm_framer_sh_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b),
                .ready_out(rdy_b), .bit_valid(vld_b), .bit_out(bit_b),
                .is_asm(asm_b), .payload_start(ps_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            asm_framer_sh_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c),
                .ready_out(rdy_c), .bit_valid(vld_c), .bit_out(bit_c),
                .is_asm(asm_c), .payload_start(ps_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(5)) u_out_vote (
                .a({rdy_a, vld_a, bit_a, asm_a, ps_a}),
                .b({rdy_b, vld_b, bit_b, asm_b, ps_b}),
                .c({rdy_c, vld_c, bit_c, asm_c, ps_c}),
                .y(out_y),
                .seu_err(out_seu)
            );

            assign {ready_out, bit_valid, bit_out, is_asm, payload_start} = out_y;
            assign seu_detected = ls_a | ls_b | ls_c | out_seu;
        end else begin : gen_single
            wire [16:0] st_s;
            wire        ls_unused;

            asm_framer_sh_v5 u_single (
                .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
                .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s),
                .ready_out(ready_out), .bit_valid(bit_valid), .bit_out(bit_out),
                .is_asm(is_asm), .payload_start(payload_start), .local_seu(ls_unused)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire
