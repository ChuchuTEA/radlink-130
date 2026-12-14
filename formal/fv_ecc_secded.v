// RadLink-130 v2 Formal: Prueba matematica infinita de Hamming (14,9) SECDED
module fv_ecc_secded (
    input wire        clk,
    input wire [8:0]  data_in,
    input wire [13:0] fault_mask
);
    wire [13:0] encoded;
    wire [13:0] corrupted = encoded ^ fault_mask;
    wire [8:0]  decoded;
    wire        sec_err;
    wire        ded_err;

    ecc_enc_14_9 u_enc (
        .data_in  (data_in),
        .code_out (encoded)
    );

    ecc_dec_14_9 u_dec (
        .code_in  (corrupted),
        .data_out (decoded),
        .sec_err  (sec_err),
        .ded_err  (ded_err)
    );

    integer i;
    reg [3:0] err_count;
    always @(*) begin
        err_count = 4'd0;
        for (i = 0; i < 14; i = i + 1)
            err_count = err_count + {3'd0, fault_mask[i]};
    end

    always @(posedge clk) begin
        // Teorema 1: Sin fallos -> dato exacto y 0 alarmas
        if (err_count == 4'd0) begin
            assert(decoded == data_in);
            assert(sec_err == 1'b0);
            assert(ded_err == 1'b0);
        end

        // Teorema 2 (SEC): Cualquier SEU de 1 bit en los 14 bits se corrige al 100%
        if (err_count == 4'd1) begin
            assert(decoded == data_in);
            assert(sec_err == 1'b1);
            assert(ded_err == 1'b0);
        end

        // Teorema 3 (DED): Cualquier MBU de 2 bits en las 91 combinaciones se detecta al 100%
        if (err_count == 4'd2) begin
            assert(sec_err == 1'b0);
            assert(ded_err == 1'b1);
        end

        // Nunca deben encenderse SEC y DED a la vez
        assert(!(sec_err && ded_err));

        // Testigos cover (SEU corregido, MBU detectado y frontera de 3 errores)
        cover(err_count == 4'd1 && sec_err && !ded_err && (decoded == data_in));
        cover(err_count == 4'd2 && !sec_err && ded_err);
        cover(err_count == 4'd3 && (decoded != data_in));
    end
endmodule