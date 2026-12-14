`timescale 1ns/1ps

module tb_asm_framer;
    reg       clk = 0;
    reg       rst_n = 0;
    reg       frame_start = 0;
    reg       valid_in = 0;
    reg [7:0] data_in = 8'd0;
    reg       bit_ready = 1'b1;

    wire rdy_raw, vld_raw, bit_raw, asm_raw, ps_raw, seu_raw;
    wire rdy_tmr, vld_tmr, bit_tmr, asm_tmr, ps_tmr, seu_tmr;

    asm_framer_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
        .ready_out(rdy_raw), .bit_valid(vld_raw), .bit_out(bit_raw),
        .is_asm(asm_raw), .payload_start(ps_raw), .seu_detected(seu_raw)
    );

    asm_framer_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in), .bit_ready(bit_ready),
        .ready_out(rdy_tmr), .bit_valid(vld_tmr), .bit_out(bit_tmr),
        .is_asm(asm_tmr), .payload_start(ps_tmr), .seu_detected(seu_tmr)
    );

    always #5 clk = ~clk;

    reg [31:0] cap_asm_raw = 32'd0, cap_asm_tmr = 32'd0;
    reg [7:0]  cap_b1_raw  = 8'd0,  cap_b1_tmr  = 8'd0;
    reg [7:0]  cap_b2_raw  = 8'd0,  cap_b2_tmr  = 8'd0;
    reg [7:0]  cap_seu_raw = 8'd0,  cap_seu_tmr = 8'd0;

    integer i;
    integer flag_err = 0;
    integer seu_hits = 0;

    initial begin
        $dumpfile("sim/asm_framer.vcd");
        $dumpvars(0, tb_asm_framer);

        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;

        // --- FASE 1: Trama nueva (ASM + Byte 1 = 0xA5 + Byte 2 = 0x3C) ---
        @(negedge clk);
        frame_start = 1'b1;
        valid_in    = 1'b1;
        data_in     = 8'hA5;
        @(posedge clk);
        @(negedge clk);
        frame_start = 1'b0;
        valid_in    = 1'b0;

        for (i = 0; i < 32; i = i + 1) begin
            @(posedge clk);
            #1;
            cap_asm_raw = {cap_asm_raw[30:0], bit_raw};
            cap_asm_tmr = {cap_asm_tmr[30:0], bit_tmr};
            if (!vld_tmr || !asm_tmr || ps_tmr) flag_err = flag_err + 1;
        end

        for (i = 0; i < 8; i = i + 1) begin
            @(posedge clk);
            #1;
            cap_b1_raw = {cap_b1_raw[6:0], bit_raw};
            cap_b1_tmr = {cap_b1_tmr[6:0], bit_tmr};
            if (!vld_tmr || asm_tmr || (ps_tmr !== (i == 0))) flag_err = flag_err + 1;
        end

        // Segundo byte de la misma trama (sin ASM y sin payload_start)
        @(negedge clk);
        valid_in = 1'b1;
        data_in  = 8'h3C;
        @(posedge clk);
        @(negedge clk);
        valid_in = 1'b0;

        for (i = 0; i < 8; i = i + 1) begin
            @(posedge clk);
            #1;
            cap_b2_raw = {cap_b2_raw[6:0], bit_raw};
            cap_b2_tmr = {cap_b2_tmr[6:0], bit_tmr};
            if (!vld_tmr || asm_tmr || ps_tmr) flag_err = flag_err + 1;
        end

        $display("[FASE 1] ASM capturado : %h (esperado 1acffc1d)", cap_asm_tmr);
        $display("[FASE 1] Payload B1/B2 : %h %h (esperado a5 3c) | Errores banderas: %0d",
                 cap_b1_tmr, cap_b2_tmr, flag_err);

        // --- FASE 2: Inyeccion SEU en byte_reg antes de serializar 0x5A ---
        @(negedge clk);
        frame_start = 1'b1;
        valid_in    = 1'b1;
        data_in     = 8'h5A;
        @(posedge clk);
        @(negedge clk);
        frame_start = 1'b0;
        valid_in    = 1'b0;

        repeat (32) @(posedge clk);

        @(negedge clk);
        $display("\n>>> [RADIACION] Impacto SEU invirtiendo byte_reg en payload 0x5A <<<");
        dut_raw.gen_single.u_single.byte_reg = dut_raw.gen_single.u_single.byte_reg ^ 8'hFF;
        dut_tmr.gen_tmr.u_lane_a.byte_reg    = dut_tmr.gen_tmr.u_lane_a.byte_reg    ^ 8'hFF;

        for (i = 0; i < 8; i = i + 1) begin
            @(posedge clk);
            #1;
            cap_seu_raw = {cap_seu_raw[6:0], bit_raw};
            cap_seu_tmr = {cap_seu_tmr[6:0], bit_tmr};
            if (seu_tmr) seu_hits = seu_hits + 1;
        end

        $display("[FASE 2] Esperado=5a | SIN TMR=%h | CON TMR=%h | Ciclos SEU=%0d",
                 cap_seu_raw, cap_seu_tmr, seu_hits);

        repeat (2) @(posedge clk);

        if (cap_asm_raw == 32'h1ACFFC1D && cap_asm_tmr == 32'h1ACFFC1D &&
            cap_b1_tmr == 8'hA5 && cap_b2_tmr == 8'h3C && flag_err == 0 &&
            cap_seu_raw != 8'h5A && cap_seu_tmr == 8'h5A && seu_hits == 8)
            $display("\n=== PASS: Inyector ASM + Serializador + TMR verificado ===");
        else
            $display("\n=== FAIL: Revisar resultados ===");

        $finish;
    end
endmodule