`default_nettype none

// RadLink-130 v5.0 - Codificador, Decodificador y Corrector Directo Hamming (14,9) SECDED
// Separa ecc_dec_14_9_v5 (lectura -> data_out) y ecc_scrub_14_9_v5 (scrubber -> code_fixed)
// para eliminar re-codificacion en el scrubber y lograr 0 warnings de senales sin uso en Verilator Lint.
module ecc_enc_14_9_v5 (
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

    wire p0 = ^hamming_word;
    assign code_out = {hamming_word, p0};
endmodule

module ecc_scrub_14_9_v5 (
    input  wire [13:0] code_in,
    output wire [13:0] code_fixed,
    output wire        sec_err,
    output wire        ded_err
);
    wire [3:0] syn;
    assign syn[0] = code_in[1] ^ code_in[3] ^ code_in[5] ^ code_in[7] ^ code_in[9] ^ code_in[11] ^ code_in[13];
    assign syn[1] = code_in[2] ^ code_in[3] ^ code_in[6] ^ code_in[7] ^ code_in[10] ^ code_in[11];
    assign syn[2] = code_in[4] ^ code_in[5] ^ code_in[6] ^ code_in[7] ^ code_in[12] ^ code_in[13];
    assign syn[3] = code_in[8] ^ code_in[9] ^ code_in[10] ^ code_in[11] ^ code_in[12] ^ code_in[13];

    wire p_overall = ^code_in;
    wire syn_nz    = |syn;
    wire syn_valid = (syn >= 4'd1) && (syn <= 4'd13);

    assign sec_err = p_overall && (!syn_nz || syn_valid);
    assign ded_err = (!p_overall && syn_nz) || (p_overall && syn_nz && !syn_valid);

    reg [13:0] one_hot_err;
    always @(*) begin
        one_hot_err = 14'd0;
        if (sec_err) begin
            case (syn)
                4'd0:  one_hot_err = 14'b00_0000_0000_0001;
                4'd1:  one_hot_err = 14'b00_0000_0000_0010;
                4'd2:  one_hot_err = 14'b00_0000_0000_0100;
                4'd3:  one_hot_err = 14'b00_0000_0000_1000;
                4'd4:  one_hot_err = 14'b00_0000_0001_0000;
                4'd5:  one_hot_err = 14'b00_0000_0010_0000;
                4'd6:  one_hot_err = 14'b00_0000_0100_0000;
                4'd7:  one_hot_err = 14'b00_0000_1000_0000;
                4'd8:  one_hot_err = 14'b00_0001_0000_0000;
                4'd9:  one_hot_err = 14'b00_0010_0000_0000;
                4'd10: one_hot_err = 14'b00_0100_0000_0000;
                4'd11: one_hot_err = 14'b00_1000_0000_0000;
                4'd12: one_hot_err = 14'b01_0000_0000_0000;
                4'd13: one_hot_err = 14'b10_0000_0000_0000;
                default: one_hot_err = 14'd0;
            endcase
        end
    end

    assign code_fixed = code_in ^ one_hot_err;
endmodule

module ecc_dec_14_9_v5 (
    input  wire [13:0] code_in,
    output wire [8:0]  data_out,
    output wire        sec_err,
    output wire        ded_err
);
    wire [3:0] syn;
    assign syn[0] = code_in[1] ^ code_in[3] ^ code_in[5] ^ code_in[7] ^ code_in[9] ^ code_in[11] ^ code_in[13];
    assign syn[1] = code_in[2] ^ code_in[3] ^ code_in[6] ^ code_in[7] ^ code_in[10] ^ code_in[11];
    assign syn[2] = code_in[4] ^ code_in[5] ^ code_in[6] ^ code_in[7] ^ code_in[12] ^ code_in[13];
    assign syn[3] = code_in[8] ^ code_in[9] ^ code_in[10] ^ code_in[11] ^ code_in[12] ^ code_in[13];

    wire p_overall = ^code_in;
    wire syn_nz    = |syn;
    wire syn_valid = (syn >= 4'd1) && (syn <= 4'd13);

    assign sec_err = p_overall && (!syn_nz || syn_valid);
    assign ded_err = (!p_overall && syn_nz) || (p_overall && syn_nz && !syn_valid);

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

`default_nettype wire
