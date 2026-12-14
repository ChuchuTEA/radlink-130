`timescale 1ns/1ps

module tb_scrambler;
    reg clk = 0;
    reg rst_n = 0;
    reg frame_start = 0;
    reg valid_in = 0;
    reg data_in = 0;

    wire v_raw, d_raw, seu_raw;
    wire v_tmr, d_tmr, seu_tmr;

    scrambler_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in),
        .valid_out(v_raw), .data_out(d_raw), .seu_detected(seu_raw)
    );

    scrambler_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in),
        .valid_out(v_tmr), .data_out(d_tmr), .seu_detected(seu_tmr)
    );

    always #5 clk = ~clk;

    // Primeros 5 bytes oficiales de la secuencia pseudoaleatoria CCSDS 131.0-B
    reg [0:39] exp_seq = 40'hFF480EC09A;
    reg [39:0] cap_raw = 40'd0;
    reg [39:0] cap_tmr = 40'd0;

    integer i;
    integer err_ccsds = 0;
    integer err_seu_raw = 0;
    integer err_seu_tmr = 0;
    integer seu_hits = 0;
    integer err_scrub = 0;

    initial begin
        $dumpfile("sim/scrambler.vcd");
        $dumpvars(0, tb_scrambler);

        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;

        // --- FASE 1: Verificar 40 bits oficiales CCSDS (entrada = ceros) ---
        for (i = 0; i < 40; i = i + 1) begin
            @(negedge clk);
            valid_in    = 1'b1;
            frame_start = (i == 0);
            data_in     = 1'b0;

            @(posedge clk);
            #1;
            cap_raw = {cap_raw[38:0], d_raw};
            cap_tmr = {cap_tmr[38:0], d_tmr};

            if (d_raw !== exp_seq[i] || d_tmr !== exp_seq[i])
                err_ccsds = err_ccsds + 1;
        end

        $display("[FASE 1] Secuencia esperada : %h", exp_seq);
        $display("[FASE 1] Salida SIN TMR     : %h", cap_raw);
        $display("[FASE 1] Salida CON TMR     : %h", cap_tmr);

        // --- FASE 2: Inyeccion de radiacion (SEU) en nueva trama ---
        for (i = 0; i < 16; i = i + 1) begin
            @(negedge clk);
            valid_in    = 1'b1;
            frame_start = (i == 0);
            data_in     = 1'b0;

            if (i == 2) begin
                $display("\n>>> [RADIACION] Impacto SEU en lfsr[7] durante ciclo 2 <<<");
                dut_raw.gen_single.u_single.lfsr = dut_raw.gen_single.u_single.lfsr ^ 8'h80;
                dut_tmr.gen_tmr.u_lane_a.lfsr    = dut_tmr.gen_tmr.u_lane_a.lfsr    ^ 8'h80;
            end

            @(posedge clk);
            #1;
            if (d_raw !== exp_seq[i]) err_seu_raw = err_seu_raw + 1;
            if (d_tmr !== exp_seq[i]) err_seu_tmr = err_seu_tmr + 1;
            if (seu_tmr)              seu_hits    = seu_hits + 1;
        end

        $display("[FASE 2] Errores SIN TMR : %0d | CON TMR : %0d | Ciclos SEU : %0d",
                 err_seu_raw, err_seu_tmr, seu_hits);

        // --- FASE 3: Autocuracion (scrubbing) al iniciar siguiente trama ---
        for (i = 0; i < 8; i = i + 1) begin
            @(negedge clk);
            valid_in    = 1'b1;
            frame_start = (i == 0);
            data_in     = 1'b0;

            @(posedge clk);
            #1;
            if (d_tmr !== exp_seq[i] || seu_tmr !== 1'b0)
                err_scrub = err_scrub + 1;
        end

        $display("[FASE 3] Autocuracion con frame_start -> errores/SEU residuales: %0d", err_scrub);

        @(negedge clk);
        valid_in = 1'b0;
        frame_start = 1'b0;
        repeat (2) @(posedge clk);

        if (err_ccsds == 0 && err_seu_raw > 0 && err_seu_tmr == 0 && seu_hits > 0 && err_scrub == 0)
            $display("\n=== PASS: Aleatorizador CCSDS + TMR + Scrubbing verificado ===");
        else
            $display("\n=== FAIL: Revisar resultados ===");

        $finish;
    end
endmodule