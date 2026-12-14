`default_nettype none

// =============================================================================
// RadLink-130 v3 - CRC-16-CCITT (CCSDS 132.0-B FECF)
// Polinomio: x^16 + x^12 + x^5 + 1 (0x1021), Init: 0xFFFF, MSB-first, Sin XORout
// Vector de prueba estandar ASCII "123456789" -> 0x29B1
// =============================================================================
module crc16_ccitt (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,       // Pulso sincronico: reinicia CRC a 0xFFFF
    input  wire        data_valid, // Procesa data_in en el flanco de clk
    input  wire [7:0]  data_in,
    output reg  [15:0] crc_out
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

    wire [15:0] crc_next = crc16_step_byte(crc_out, data_in);

        always @(posedge clk) begin        if (!rst_n) begin
            crc_out <= 16'hFFFF;
        end else if (init) begin
            crc_out <= 16'hFFFF;
        end else if (data_valid) begin
            crc_out <= crc_next;
        end
    end

endmodule

`default_nettype wire