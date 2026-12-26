// Modelo de referencia CCSDS, escrito aparte del RTL (otras formulas para lo mismo):
//  - secuencia del aleatorizador: tabla de la norma (CCSDS 131.0-B), no un LFSR
//  - convolucional: mascaras octales 171 y 133 sobre los ultimos 7 bits
//  - CRC-16: formula por bytes, no por bits
localparam integer REF_MAX = 1 << 20;
reg        exp_c1 [0:REF_MAX-1];
reg        exp_c2 [0:REF_MAX-1];
integer    exp_n;
reg [6:0]  ref_hist;                      // ref_hist[6] = bit actual
reg [7:0]  fr [0:255];                    // bytes de la trama, sin CRC
localparam [511:0] PN = {
    256'hFF480EC09A0D70BC8E2C93ADA7B746CE5A977DCC32A2BF3E0A10F18894CDEAB1,
    256'hFE901D81341AE1791C59275B4F6E8D9CB52EFB9865457E7C1421E311299BD563};

task ref_reset; begin exp_n = 0; ref_hist = 7'd0; end endtask

task ref_bit(input b);
    begin
        ref_hist      = {b, ref_hist[6:1]};
        exp_c1[exp_n] = ^(ref_hist & 7'o171);
        exp_c2[exp_n] = ~^(ref_hist & 7'o133);
        exp_n         = exp_n + 1;
    end
endtask

function [15:0] ref_crc(input integer n);
    integer i; reg [15:0] c; reg [7:0] x;
    begin
        c = 16'hFFFF;
        for (i = 0; i < n; i = i + 1) begin
            x = c[15:8] ^ fr[i];
            x = x ^ (x >> 4);
            c = (c << 8) ^ ({8'd0, x} << 12) ^ ({8'd0, x} << 5) ^ {8'd0, x};
        end
        ref_crc = c;
    end
endfunction

// Lo mismo, con los n bytes tal cual: sin agregar el CRC
task ref_bytes(input integer n);
    integer i, j; reg [31:0] asm_w; reg [7:0] b;
    begin
        asm_w = 32'h1ACFFC1D;
        for (i = 31; i >= 0; i = i - 1) ref_bit(asm_w[i]);
        for (i = 0; i < n; i = i + 1) begin
            b = fr[i] ^ PN[8*(63 - i) +: 8];
            for (j = 7; j >= 0; j = j - 1) ref_bit(b[j]);
        end
    end
endtask

// Agrega a la lista esperada una trama de n bytes + FECF
task ref_frame(input integer n);
    integer i, j; reg [31:0] asm_w; reg [7:0] b; reg [15:0] c;
    begin
        asm_w = 32'h1ACFFC1D;
        c     = ref_crc(n);
        for (i = 31; i >= 0; i = i - 1) ref_bit(asm_w[i]);
        for (i = 0; i < n + 2; i = i + 1) begin
            b = (i < n) ? fr[i] : (i == n) ? c[15:8] : c[7:0];
            b = b ^ PN[8*(63 - i) +: 8];
            for (j = 7; j >= 0; j = j - 1) ref_bit(b[j]);
        end
    end
endtask
