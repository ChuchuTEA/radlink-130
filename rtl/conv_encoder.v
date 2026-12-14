// RadLink-130 - Bloque 1: Codificador Convolucional CCSDS (K=7, tasa 1/2)
// Estandar CCSDS 131.0-B: G1 = 171_8 (1111001), G2 = 133_8 (1011011, invertido)

module conv_encoder (
    input  wire clk,
    input  wire rst_n,
    input  wire valid_in,
    input  wire data_in,
    output reg  valid_out,
    output reg  c1_out,
    output reg  c2_out
);
    // 6 flip-flops de retardo (K - 1 = 6)
    reg [5:0] shift_reg;

    wire c1_next = data_in ^ shift_reg[0] ^ shift_reg[1] ^ shift_reg[2] ^ shift_reg[5];
    wire c2_next = ~(data_in ^ shift_reg[1] ^ shift_reg[2] ^ shift_reg[4] ^ shift_reg[5]);

    always @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 6'b000000;
            valid_out <= 1'b0;
            c1_out    <= 1'b0;
            c2_out    <= 1'b0;
        end else if (valid_in) begin
            shift_reg <= {shift_reg[4:0], data_in};
            c1_out    <= c1_next;
            c2_out    <= c2_next;
            valid_out <= 1'b1;
        end else begin
            valid_out <= 1'b0;
        end
    end
endmodule