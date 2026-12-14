`timescale 1ns/1ps

module tb_radlink_soc;
    reg  clk      = 0;
    reg  rst_n    = 0;
    reg  tx_en    = 0;
    reg  spi_cs_n = 1;
    reg  spi_sck  = 0;
    reg  spi_mosi = 0;

    wire miso_raw, vld_raw, c1_raw, c2_raw, busy_raw, seu_raw;
    wire miso_tmr, vld_tmr, c1_tmr, c2_tmr, busy_tmr, seu_tmr;

    radlink_soc_top #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_raw),
        .tx_valid(vld_raw), .tx_c1(c1_raw), .tx_c2(c2_raw),
        .tx_busy(busy_raw), .seu_detected(seu_raw)
    );

    radlink_soc_top #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_tmr),
        .tx_valid(vld_tmr), .tx_c1(c1_tmr), .tx_c2(c2_tmr),
        .tx_busy(busy_tmr), .seu_detected(seu_tmr)
    );

    // Reloj de sistema 100 MHz (10 ns) | SPI a 10 MHz (semiperiodo 50 ns)
    always #5 clk = ~clk;

    localparam [31:0] CCSDS_ASM = 32'h1ACFFC1D;
    reg [7:0]  payload [0:3];
    reg [0:63] gold_c1;
    reg [0:63] gold_c2;

    reg [7:0] g_lfsr;
    reg [5:0] g_shift;
    reg       g_bit, g_fb;
    integer   k, b_idx, bit_i;

    reg       capture_en = 0;
    integer   sym_idx    = 0;
    integer   err_raw    = 0;
    integer   err_tmr    = 0;
    integer   timeout    = 0;

    reg [7:0] id_raw, id_tmr;
    reg [7:0] st_raw, st_tmr;
    reg [7:0] seu_spi_raw, seu_spi_tmr;
    reg [7:0] seu_clr_raw, seu_clr_tmr;
    reg [7:0] dummy_r, dummy_t;
    integer   f2_err_raw, f2_err_tmr;
    integer   f3_err_raw, f3_err_tmr;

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

    task spi_xfer_byte(input [7:0] tx_b, output [7:0] rx_r, output [7:0] rx_t);
        integer b;
    begin
        rx_r = 8'd0;
        rx_t = 8'd0;
        for (b = 7; b >= 0; b = b - 1) begin
            spi_mosi = tx_b[b];
            #50;
            spi_sck = 1'b1;
            rx_r    = {rx_r[6:0], miso_raw};
            rx_t    = {rx_t[6:0], miso_tmr};
            #50;
            spi_sck = 1'b0;
        end
    end
    endtask

    task spi_read_reg(input [7:0] cmd, output [7:0] val_r, output [7:0] val_t);
    begin
        spi_cs_n = 1'b0;
        #50;
        spi_xfer_byte(cmd, dummy_r, dummy_t);
        spi_xfer_byte(8'h00, val_r, val_t);
        #50;
        spi_cs_n = 1'b1;
        #50;
    end
    endtask

    task spi_send_cmd(input [7:0] cmd);
    begin
        spi_cs_n = 1'b0;
        #50;
        spi_xfer_byte(cmd, dummy_r, dummy_t);
        #50;
        spi_cs_n = 1'b1;
        #50;
    end
    endtask

    task spi_burst_frame;
    begin
        spi_cs_n = 1'b0;
        #50;
        spi_xfer_byte(8'h01, dummy_r, dummy_t); // CMD_TX_START
        spi_xfer_byte(payload[0], dummy_r, dummy_t);
        spi_xfer_byte(payload[1], dummy_r, dummy_t);
        spi_xfer_byte(payload[2], dummy_r, dummy_t);
        spi_xfer_byte(payload[3], dummy_r, dummy_t);
        #50;
        spi_cs_n = 1'b1;
        #50;
    end
    endtask

    task wait_symbols(input integer target);
    begin
        timeout = 0;
        while (sym_idx < target && timeout < 600) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
    end
    endtask

    initial begin
        $dumpfile("sim/radlink_soc.vcd");
        $dumpvars(0, tb_radlink_soc);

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
                b_idx  = (k - 32) / 8;
                bit_i  = 7 - ((k - 32) % 8);
                g_bit  = payload[b_idx][bit_i] ^ g_lfsr[7];
                g_fb   = g_lfsr[7] ^ g_lfsr[4] ^ g_lfsr[2] ^ g_lfsr[0];
                g_lfsr = {g_lfsr[6:0], g_fb};
            end
            gold_c1[k] = g_bit ^ g_shift[0] ^ g_shift[1] ^ g_shift[2] ^ g_shift[5];
            gold_c2[k] = ~(g_bit ^ g_shift[1] ^ g_shift[2] ^ g_shift[4] ^ g_shift[5]);
            g_shift    = {g_shift[4:0], g_bit};
        end

        // Reset inicial
        rst_n = 0;
        tx_en = 0;
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        repeat (4) @(posedge clk);

        // --- FASE 1: Identificacion por SPI (WHO_AM_I) ---
        spi_read_reg(8'h06, id_raw, id_tmr);
        $display("[FASE 1 - SPI WHO_AM_I] Esperado=13 | SIN TMR=%h | CON TMR=%h", id_raw, id_tmr);

        // --- FASE 2: Rafaga SPI de 4 bytes + Transmision CCSDS nominal ---
        spi_burst_frame();
        spi_read_reg(8'h03, st_raw, st_tmr);
        $display("[FASE 2 - FIFO ENCOLADO] STATUS=%h (fifo_count=%0d/16)", st_tmr, st_tmr[4:0]);

        sym_idx    = 0;
        err_raw    = 0;
        err_tmr    = 0;
        capture_en = 1;
        tx_en      = 1;
        wait_symbols(64);
        repeat (4) @(posedge clk);
        capture_en = 0;
        tx_en      = 0;
        f2_err_raw = err_raw;
        f2_err_tmr = err_tmr;
        $display("[FASE 2 - TX NOMINAL] Simbolos: %0d/64 | Errores SIN TMR: %0d | CON TMR: %0d",
                 sym_idx, f2_err_raw, f2_err_tmr);

        // --- FASE 3: Tormenta SEU (FIFO + Scrambler + Conv) + Lectura por SPI ---
        @(negedge clk);
        rst_n = 0;
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        repeat (4) @(posedge clk);

        spi_burst_frame();

        $display("\n>>> [SEU #1] Impacto en frame_fifo (Rama A, mem[2] = 0xA5) <<<");
        dut_raw.u_fifo.gen_single.u_single.mem[2] = dut_raw.u_fifo.gen_single.u_single.mem[2] ^ 9'h1FF;
        dut_tmr.u_fifo.gen_tmr.u_lane_a.mem[2]    = dut_tmr.u_fifo.gen_tmr.u_lane_a.mem[2]    ^ 9'h1FF;

        sym_idx    = 0;
        err_raw    = 0;
        err_tmr    = 0;
        capture_en = 1;
        tx_en      = 1;

        wait_symbols(40);
        @(negedge clk);
        $display(">>> [SEU #2] Impacto en scrambler (Rama B, LFSR) <<<");
        dut_raw.u_tx.u_scrambler.gen_single.u_single.lfsr = dut_raw.u_tx.u_scrambler.gen_single.u_single.lfsr ^ 8'h80;
        dut_tmr.u_tx.u_scrambler.gen_tmr.u_lane_b.lfsr    = dut_tmr.u_tx.u_scrambler.gen_tmr.u_lane_b.lfsr    ^ 8'h80;

        wait_symbols(52);
        @(negedge clk);
        $display(">>> [SEU #3] Impacto en conv_encoder (Rama C, shift_reg) <<<");
        dut_raw.u_tx.u_conv.gen_single.u_single.shift_reg = dut_raw.u_tx.u_conv.gen_single.u_single.shift_reg ^ 6'b000100;
        dut_tmr.u_tx.u_conv.gen_tmr.u_lane_c.shift_reg    = dut_tmr.u_tx.u_conv.gen_tmr.u_lane_c.shift_reg    ^ 6'b000100;

        wait_symbols(64);
        repeat (4) @(posedge clk);
        capture_en = 0;
        tx_en      = 0;
        f3_err_raw = err_raw;
        f3_err_tmr = err_tmr;

        spi_read_reg(8'h04, seu_spi_raw, seu_spi_tmr);
        spi_send_cmd(8'h05); // CMD_CLEAR_SEU
        spi_read_reg(8'h04, seu_clr_raw, seu_clr_tmr);

        $display("[FASE 3 - TORMENTA SOC] Simbolos: %0d/64 | Errores SIN TMR: %0d | CON TMR: %0d",
                 sym_idx, f3_err_raw, f3_err_tmr);
        $display("[FASE 3 - SPI TELEMETRIA] seu_count leido=%0d | tras CLEAR_SEU=%0d",
                 seu_spi_tmr, seu_clr_tmr);

        if (id_raw == 8'h13 && id_tmr == 8'h13 && st_tmr[4:0] == 5'd4 &&
            f2_err_raw == 0 && f2_err_tmr == 0 &&
            f3_err_raw > 10 && f3_err_tmr == 0 &&
            seu_spi_tmr > 8'd0 && seu_clr_tmr == 8'd0)
            $display("\n=== PASS: RadLink-130 SoC (SPI + FIFO + CCSDS + TMR) verificado ===");
        else
            $display("\n=== FAIL: Revisar resultados ===");

        $finish;
    end
endmodule