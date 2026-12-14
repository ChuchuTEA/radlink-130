// RadLink-130 - Bloque 3: Inyector ASM (0x1ACFFC1D) + Serializador de bytes MSB-first
// Estandar CCSDS 131.0-B: antepone ASM sin aleatorizar y serializa payload byte a byte

module asm_framer (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire [7:0] data_in,
    input  wire       bit_ready,
    output wire       ready_out,
    output reg        bit_valid,
    output reg        bit_out,
    output reg        is_asm,
    output reg        payload_start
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

    wire [4:0] asm_idx  = 5'd31 - bit_cnt;
    wire [2:0] byte_idx = 3'd7  - bit_cnt[2:0];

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
            case (state)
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

                        if (bit_cnt == 5'd31) begin
                            bit_cnt <= 5'd0;
                            if (buf_valid) begin
                                state     <= S_DATA;
                                buf_valid <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            bit_cnt <= bit_cnt + 5'd1;
                        end
                    end else begin
                        bit_valid     <= 1'b0;
                        payload_start <= 1'b0;
                    end
                end

                S_DATA: begin
                    if (bit_ready) begin
                        bit_valid         <= 1'b1;
                        bit_out           <= byte_reg[byte_idx];
                        is_asm            <= 1'b0;
                        payload_start     <= first_payload_bit;
                        first_payload_bit <= 1'b0;

                        if (bit_cnt[2:0] == 3'd7) begin
                            bit_cnt <= 5'd0;
                            state   <= S_IDLE;
                        end else begin
                            bit_cnt <= bit_cnt + 5'd1;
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