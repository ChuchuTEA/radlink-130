// RadLink-130 v2: Codificador y Decodificador Hamming (14,9) SECDED
// Protege 9 bits ({frame_start, data[7:0]}) con 5 bits de paridad (14 bits totales)
// Corrige 100% de errores simples (SEC) y detecta 100% de errores dobles (DED / MBU)

module ecc_enc_14_9 (
    input  wire [8:0]  data_in,
    output wire [13:0] code_out
);
    wire p1 = data_in[0] ^ data_in[1] ^ data_in[3] ^ data_in[4] ^ data_in[6] ^ data_in[8];
    wire p2 = data_in[0] ^ data_in[2] ^ data_in[3] ^ data_in[5] ^ data_in[6];
    wire p4 = data_in[1] ^ data_in[2] ^ data_in[3] ^ data_in[7] ^ data_in[8];
    wire p8 = data_in[4] ^ data_in[5] ^ data_in[6] ^ data_in[7] ^ data_in[8];

    wire [13:1] hamming_word = {
        data_in[8], data_in[7], data_in[6], data_in[5], data_in[4], p8,
        data_in[3], data_in[2], data_in[1], p4,
        data_in[0], p2, p1
    };

    wire p0 = ^hamming_word; // Paridad global par para deteccion de doble error (DED)

    assign code_out = {hamming_word, p0};
endmodule

module ecc_dec_14_9 (
    input  wire [13:0] code_in,
    output wire [8:0]  data_out,
    output wire        sec_err,   // 1 error corregido (SEU simple)
    output wire        ded_err    // 2+ errores detectados no corregibles (MBU)
);
    wire [3:0] syn;
    assign syn[0] = code_in[1] ^ code_in[3] ^ code_in[5] ^ code_in[7] ^ code_in[9] ^ code_in[11] ^ code_in[13];
    assign syn[1] = code_in[2] ^ code_in[3] ^ code_in[6] ^ code_in[7] ^ code_in[10] ^ code_in[11];
    assign syn[2] = code_in[4] ^ code_in[5] ^ code_in[6] ^ code_in[7] ^ code_in[12] ^ code_in[13];
    assign syn[3] = code_in[8] ^ code_in[9] ^ code_in[10] ^ code_in[11] ^ code_in[12] ^ code_in[13];

    wire p_overall = ^code_in;
    wire syn_nz    = |syn;
    wire syn_valid = (syn >= 4'd1) && (syn <= 4'd13);

    // SEC: paridad impar y sindrome 0 (error en p0) o en rango 1..13
    assign sec_err = p_overall && (!syn_nz || syn_valid);

    // DED: paridad par con sindrome != 0 (2 errores) o sindrome fuera de rango (3+ errores)
    assign ded_err = (!p_overall && syn_nz) || (p_overall && syn_nz && !syn_valid);

    // Correccion combinacional de los 9 bits de datos
    assign data_out[0] = code_in[3]  ^ (p_overall && (syn == 4'd3));
    assign data_out[1] = code_in[5]  ^ (p_overall && (syn == 4'd5));
    assign data_out[2] = code_in[6]  ^ (p_overall && (syn == 4'd6));
    assign data_out[3] = code_in[7]  ^ (p_overall && (syn == 4'd7));
    assign data_out[4] = code_in[9]  ^ (p_overall && (syn == 4'd9));
    assign data_out[5] = code_in[10] ^ (p_overall && (syn == 4'd10));
    assign data_out[6] = code_in[11] ^ (p_overall && (syn == 4'd11));
    assign data_out[7] = code_in[12] ^ (p_overall && (syn == 4'd12));
    assign data_out[8] = code_in[13] ^ (p_overall && (syn == 4'd13));
endmodule