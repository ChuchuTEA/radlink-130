`default_nettype none

// RadLink-130 v5.2 - CRC-16-CCITT (FECF de CCSDS 132.0-B)
// Un bloque por rama. Recibe el estado ya votado por la rama y entrega sus registros.
module crc16_ccitt_core_v52 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    input  wire [15:0] v_crc,          // estado votado
    output reg  [15:0] crc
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

    always @(posedge clk) begin
        if (!rst_n || init)
            crc <= 16'hFFFF;
        else if (data_valid)
            crc <= crc16_step_byte(v_crc, data_in);
        else
            crc <= v_crc;
    end
endmodule

`default_nettype wire
