// RadLink-130 - Bloque 2: Aleatorizador (Pseudo-Randomizer) CCSDS 131.0-B
// Polinomio: h(x) = x^8 + x^7 + x^5 + x^3 + 1 | Semilla inicial: 8'hFF

module scrambler (
    input  wire clk,
    input  wire rst_n,
    input  wire frame_start,
    input  wire valid_in,
    input  wire data_in,
    output reg  valid_out,
    output reg  data_out
);
    reg [7:0] lfsr;

    // Permite reiniciar la semilla en el mismo ciclo del primer bit de trama
    wire [7:0] lfsr_cur = frame_start ? 8'hFF : lfsr;
    wire fb = lfsr_cur[7] ^ lfsr_cur[4] ^ lfsr_cur[2] ^ lfsr_cur[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            lfsr      <= 8'hFF;
            valid_out <= 1'b0;
            data_out  <= 1'b0;
        end else if (valid_in) begin
            data_out  <= data_in ^ lfsr_cur[7];
            lfsr      <= {lfsr_cur[6:0], fb};
            valid_out <= 1'b1;
        end else begin
            valid_out <= 1'b0;
            if (frame_start) begin
                lfsr <= 8'hFF;
            end
        end
    end
endmodule