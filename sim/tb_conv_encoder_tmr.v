`timescale 1ns/1ps

module tb_conv_encoder_tmr;
    reg clk = 0;
    reg rst_n = 0;
    reg valid_in = 0;
    reg data_in = 0;

    wire v_raw, c1_raw, c2_raw, seu_raw;
    wire v_tmr, c1_tmr, c2_tmr, seu_tmr;

    // Sin proteccion (TMR = 0)
    conv_encoder_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
        .valid_out(v_raw), .c1_out(c1_raw), .c2_out(c2_raw), .seu_detected(seu_raw)
    );

    // Endurecido contra radiacion (TMR = 1)
    conv_encoder_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in),
        .valid_out(v_tmr), .c1_out(c1_tmr), .c2_out(c2_tmr), .seu_detected(seu_tmr)
    );

    always #5 clk = ~clk;

    reg [0:6] exp_c1 = 7'b1111001;
    reg [0:6] exp_c2 = 7'b0100100;
    integer i;
    integer err_raw = 0;
    integer err_tmr = 0;
    integer seu_count = 0;

    initial begin
        $dumpfile("sim/conv_encoder_tmr.vcd");
        $dumpvars(0, tb_conv_encoder_tmr);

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

            // Impacto de radiacion (SEU) en el ciclo 2 sobre shift_reg[1]
            if (i == 2) begin
                $display("  >>> [RADIACION] Impacto SEU inyectado en shift_reg[1] (ciclo 2) <<<");
                dut_raw.gen_single.u_single.shift_reg = dut_raw.gen_single.u_single.shift_reg ^ 6'b000010;
                dut_tmr.gen_tmr.u_lane_a.shift_reg    = dut_tmr.gen_tmr.u_lane_a.shift_reg    ^ 6'b000010;
            end

            @(posedge clk);
            #1;

            if (c1_raw !== exp_c1[i] || c2_raw !== exp_c2[i])
                err_raw = err_raw + 1;

            if (c1_tmr !== exp_c1[i] || c2_tmr !== exp_c2[i])
                err_tmr = err_tmr + 1;

            if (seu_tmr)
                seu_count = seu_count + 1;

            $display("Ciclo %0d | Esp=%b%b | Sin TMR=%b%b | Con TMR=%b%b | seu_detected=%b",
                     i, exp_c1[i], exp_c2[i], c1_raw, c2_raw, c1_tmr, c2_tmr, seu_tmr);
        end

        @(negedge clk);
        valid_in = 0;
        data_in  = 0;
        repeat (2) @(posedge clk);

        $display("\n--- RESUMEN INYECCION DE RADIACION ---");
        $display("Errores en salida SIN TMR : %0d", err_raw);
        $display("Errores en salida CON TMR : %0d", err_tmr);
        $display("Ciclos con SEU detectado  : %0d", seu_count);

        if (err_raw > 0 && err_tmr == 0 && seu_count > 0)
            $display("=== PASS: TMR enmascaro el impacto y alerto por seu_detected ===");
        else
            $display("=== FAIL: Revisar comportamiento de TMR ===");

        $finish;
    end
endmodule