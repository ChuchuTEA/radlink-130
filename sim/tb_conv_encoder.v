`timescale 1ns/1ps

module tb_conv_encoder;
    reg clk = 0;
    reg rst_n = 0;
    reg valid_in = 0;
    reg data_in = 0;

    wire valid_out;
    wire c1_out;
    wire c2_out;

    conv_encoder dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_in),
        .data_in   (data_in),
        .valid_out (valid_out),
        .c1_out    (c1_out),
        .c2_out    (c2_out)
    );

    // Reloj de 100 MHz (periodo 10 ns)
    always #5 clk = ~clk;

    // Respuesta esperada al impulso:
    // G1 = 171_8 = 1111001
    // G2 = ~133_8 = ~1011011 = 0100100 (inversion CCSDS)
    reg [0:6] exp_c1 = 7'b1111001;
    reg [0:6] exp_c2 = 7'b0100100;
    integer i;
    integer errors = 0;

    initial begin
        $dumpfile("sim/conv_encoder.vcd");
        $dumpvars(0, tb_conv_encoder);

        rst_n = 0;
        valid_in = 0;
        data_in = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;

        for (i = 0; i < 7; i = i + 1) begin
            @(negedge clk);
            valid_in = 1;
            data_in  = (i == 0) ? 1'b1 : 1'b0;

            @(posedge clk);
            #1;
            $display("Ciclo %0d | in=%b -> c1=%b (esp %b), c2=%b (esp %b)",
                     i, data_in, c1_out, exp_c1[i], c2_out, exp_c2[i]);

            if (valid_out !== 1'b1 || c1_out !== exp_c1[i] || c2_out !== exp_c2[i]) begin
                $display("  [ERROR] Discrepancia en ciclo %0d", i);
                errors = errors + 1;
            end
        end

        @(negedge clk);
        valid_in = 0;
        data_in  = 0;
        repeat (2) @(posedge clk);

        if (errors == 0)
            $display("\n=== PASS: Codificador CCSDS (7, 1/2) verificado ===");
        else
            $display("\n=== FAIL: %0d errores detectados ===", errors);

        $finish;
    end
endmodule