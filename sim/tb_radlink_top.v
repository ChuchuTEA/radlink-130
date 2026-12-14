`timescale 1ns/1ps

module tb_radlink_top;
    reg        clk = 0;
    reg        rst_n = 0;
    reg        frame_start = 0;
    reg        valid_in = 0;
    reg  [7:0] data_in = 8'd0;
    reg        seu_clear = 0;

    wire       rdy_raw, vld_raw, c1_raw, c2_raw, seu_raw;
    wire [7:0] cnt_raw;

    wire       rdy_tmr, vld_tmr, c1_tmr, c2_tmr, seu_tmr;
    wire [7:0] cnt_tmr;

    radlink_top #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in), .seu_clear(seu_clear),
        .ready_out(rdy_raw), .tx_valid(vld_raw), .tx_c1(c1_raw), .tx_c2(c2_raw),
        .seu_detected(seu_raw), .seu_count(cnt_raw)
    );

    radlink_top #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in), .seu_clear(seu_clear),
        .ready_out(rdy_tmr), .tx_valid(vld_tmr), .tx_c1(c1_tmr), .tx_c2(c2_tmr),
        .seu_detected(seu_tmr), .seu_count(cnt_tmr)
    );

    always #5 clk = ~clk;

    // Modelo dorado CCSDS (ASM 32 bits + 4 bytes de payload = 64 pares c1/c2)
    localparam [31:0] CCSDS_ASM = 32'h1ACFFC1D;
    reg [7:0]  payload [0:3];
    reg [0:63] gold_c1;
    reg [0:63] gold_c2;

    reg [7:0] g_lfsr;
    reg [5:0] g_shift;
    reg       g_bit, g_fb;
    integer   k, b_idx, bit_i;

    reg       capture_en = 0;
    integer   sym_idx = 0;
    integer   err_raw = 0;
    integer   err_tmr = 0;
    integer   timeout = 0;
    integer   f1_err_raw, f1_err_tmr;
    integer   f2_err_raw, f2_err_tmr;
    reg [7:0] f2_seu_cnt;

    // Monitor sincronizado contra modelo dorado
    always @(posedge clk) begin
        #1;
        if (capture_en && vld_tmr) begin
            if (sym_idx < 64) begin
                if (c1_raw !== gold_c1[sym_idx] || c2_raw !== gold_c2[sym_idx])
                    err_raw = err_raw + 1;
                if (c1_tmr !== gold_c1[sym_idx] || c2_tmr !== gold_c2[sym_idx])
                    err_tmr = err_tmr + 1;
                sym_idx = sym_idx + 1;
            end
        end
    end

    task send_byte(input f_start, input [7:0] b);
    begin
        while (!rdy_tmr) begin
            @(posedge clk);
            #1;
        end
        @(negedge clk);
        frame_start = f_start;
        valid_in    = 1'b1;
        data_in     = b;
        @(posedge clk);
        @(negedge clk);
        frame_start = 1'b0;
        valid_in    = 1'b0;
    end
    endtask

    task wait_frame_done;
    begin
        timeout = 0;
        while (sym_idx < 64 && timeout < 300) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        repeat (2) @(posedge clk);
    end
    endtask

    initial begin
        $dumpfile("sim/radlink_top.vcd");
        $dumpvars(0, tb_radlink_top);

        // Construir vector dorado CCSDS completo
        payload[0] = 8'h00;
        payload[1] = 8'h55;
        payload[2] = 8'hA5;
        payload[3] = 8'hFF;

        g_lfsr  = 8'hFF;
        g_shift = 6'd0;

        for (k = 0; k < 64; k = k + 1) begin
            if (k < 32) begin
                g_bit = CCSDS_ASM[31 - k];
            end else begin
                b_idx = (k - 32) / 8;
                bit_i = 7 - ((k - 32) % 8);
                g_bit = payload[b_idx][bit_i] ^ g_lfsr[7];
                g_fb  = g_lfsr[7] ^ g_lfsr[4] ^ g_lfsr[2] ^ g_lfsr[0];
                g_lfsr = {g_lfsr[6:0], g_fb};
            end
            gold_c1[k] = g_bit ^ g_shift[0] ^ g_shift[1] ^ g_shift[2] ^ g_shift[5];
            gold_c2[k] = ~(g_bit ^ g_shift[1] ^ g_shift[2] ^ g_shift[4] ^ g_shift[5]);
            g_shift    = {g_shift[4:0], g_bit};
        end

        // --- FASE 1: Trama completa nominal (sin radiacion) ---
        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n      = 1;
        sym_idx    = 0;
        err_raw    = 0;
        err_tmr    = 0;
        capture_en = 1;

        send_byte(1'b1, payload[0]);
        send_byte(1'b0, payload[1]);
        send_byte(1'b0, payload[2]);
        send_byte(1'b0, payload[3]);
        wait_frame_done();

        capture_en = 0;
        f1_err_raw = err_raw;
        f1_err_tmr = err_tmr;
        $display("[FASE 1 - NOMINAL] Simbolos verificados: %0d/64 | Errores SIN TMR: %0d | CON TMR: %0d | seu_count: %0d",
                 sym_idx, f1_err_raw, f1_err_tmr, cnt_tmr);

        // --- FASE 2: Tormenta de radiacion (3 impactos en ramas A, B y C) ---
        @(negedge clk);
        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n      = 1;
        sym_idx    = 0;
        err_raw    = 0;
        err_tmr    = 0;
        capture_en = 1;

        send_byte(1'b1, payload[0]);

        // Impacto 1: Rama A de asm_framer al capturar payload[1]
        send_byte(1'b0, payload[1]);
        $display(">>> [SEU #1] Impacto en asm_framer (Rama A) sobre byte 0x55 <<<");
        dut_raw.u_framer.gen_single.u_single.byte_reg = dut_raw.u_framer.gen_single.u_single.byte_reg ^ 8'hFF;
        dut_tmr.u_framer.gen_tmr.u_lane_a.byte_reg    = dut_tmr.u_framer.gen_tmr.u_lane_a.byte_reg    ^ 8'hFF;

        // Impacto 2: Rama B de scrambler durante payload[2]
        send_byte(1'b0, payload[2]);
        repeat (2) @(posedge clk);
        @(negedge clk);
        $display(">>> [SEU #2] Impacto en scrambler (Rama B) sobre LFSR <<<");
        dut_raw.u_scrambler.gen_single.u_single.lfsr = dut_raw.u_scrambler.gen_single.u_single.lfsr ^ 8'h80;
        dut_tmr.u_scrambler.gen_tmr.u_lane_b.lfsr    = dut_tmr.u_scrambler.gen_tmr.u_lane_b.lfsr    ^ 8'h80;

        // Impacto 3: Rama C de conv_encoder durante payload[3]
        send_byte(1'b0, payload[3]);
        repeat (2) @(posedge clk);
        @(negedge clk);
        $display(">>> [SEU #3] Impacto en conv_encoder (Rama C) sobre shift_reg <<<");
        dut_raw.u_conv.gen_single.u_single.shift_reg = dut_raw.u_conv.gen_single.u_single.shift_reg ^ 6'b000100;
        dut_tmr.u_conv.gen_tmr.u_lane_c.shift_reg    = dut_tmr.u_conv.gen_tmr.u_lane_c.shift_reg    ^ 6'b000100;

        wait_frame_done();
        capture_en = 0;
        f2_err_raw = err_raw;
        f2_err_tmr = err_tmr;
        f2_seu_cnt = cnt_tmr;

        $display("[FASE 2 - TORMENTA SEU] Simbolos: %0d/64 | Errores SIN TMR: %0d | CON TMR: %0d | seu_count: %0d",
                 sym_idx, f2_err_raw, f2_err_tmr, f2_seu_cnt);

        // Probar limpieza del contador de telemetria
        @(negedge clk);
        seu_clear = 1'b1;
        @(posedge clk);
        @(negedge clk);
        seu_clear = 1'b0;
        #1;
        $display("[FASE 3 - TELEMETRIA] seu_count tras seu_clear: %0d", cnt_tmr);

        if (f1_err_raw == 0 && f1_err_tmr == 0 &&
            f2_err_raw > 10 && f2_err_tmr == 0 &&
            f2_seu_cnt > 0 && cnt_tmr == 8'd0)
            $display("\n=== PASS: RadLink-130 completo verificado bajo tormenta SEU multi-etapa ===");
        else
            $display("\n=== FAIL: Revisar resultados ===");

        $finish;
    end
endmodule