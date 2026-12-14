`timescale 1ns/1ps
`default_nettype none

module tb_radlink_soc_v3;
    reg  clk      = 1'b0;
    reg  rst_n    = 1'b0;
    reg  tx_en    = 1'b0;
    reg  spi_cs_n = 1'b1;
    reg  spi_sck  = 1'b0;
    reg  spi_mosi = 1'b0;

    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;

    // Reloj de sistema 50 MHz (periodo 20 ns)
    always #10 clk = ~clk;

    radlink_soc_v3_top #(.TMR(1)) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .tx_valid     (tx_valid),
        .tx_c1        (tx_c1),
        .tx_c2        (tx_c2),
        .tx_busy      (tx_busy),
        .seu_detected (seu_detected),
        .mbu_detected (mbu_detected)
    );

    integer tx_symbols = 0;
    integer errors     = 0;

    always @(posedge clk) begin
        if (rst_n && tx_valid)
            tx_symbols = tx_symbols + 1;
    end

    // Transferencia SPI Modo 0 (f_sck = f_clk / 10 = 5 MHz)
    task spi_xfer(input [7:0] tx_b, output [7:0] rx_b);
        integer i;
        begin
            rx_b = 8'h00;
            for (i = 7; i >= 0; i = i - 1) begin
                spi_mosi = tx_b[i];
                repeat (5) @(posedge clk);
                spi_sck = 1'b1;
                rx_b[i] = spi_miso;
                repeat (5) @(posedge clk);
                spi_sck = 1'b0;
            end
        end
    endtask

    task spi_read_reg(input [7:0] cmd, output [7:0] val);
        reg [7:0] dummy;
        begin
            spi_cs_n = 1'b0;
            repeat (4) @(posedge clk);
            spi_xfer(cmd, dummy);
            spi_xfer(8'h00, val);
            repeat (4) @(posedge clk);
            spi_cs_n = 1'b1;
            repeat (6) @(posedge clk);
        end
    endtask

    reg [7:0] r, crc_hi, crc_lo, st_before, st_after, seu_cnt, mbu_cnt;

    initial begin
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // 1) WHO_AM_I -> debe devolver 0x30
        spi_read_reg(8'h06, r);
        $display("[TEST 1] WHO_AM_I       = 0x%02X (esperado 0x30)", r);
        if (r !== 8'h30) errors = errors + 1;

        // 2) Enviar payload estandar CCSDS "123456789" (9 bytes) con TX pausado
        spi_cs_n = 1'b0;
        repeat (4) @(posedge clk);
        spi_xfer(8'h01, r); // CMD_TX_START (inicia CRC a 0xFFFF)
        spi_xfer("1", r); spi_xfer("2", r); spi_xfer("3", r);
        spi_xfer("4", r); spi_xfer("5", r); spi_xfer("6", r);
        spi_xfer("7", r); spi_xfer("8", r); spi_xfer("9", r);
        repeat (4) @(posedge clk);
        spi_cs_n = 1'b1;
        repeat (6) @(posedge clk);

        // 3) Leer CRC-16-CCITT calculado por hardware -> debe ser 0x29B1
        spi_read_reg(8'h08, crc_hi);
        spi_read_reg(8'h09, crc_lo);
        $display("[TEST 2] CRC-16 FECF    = 0x%02X%02X (esperado 0x29B1)", crc_hi, crc_lo);
        if ({crc_hi, crc_lo} !== 16'h29B1) errors = errors + 1;

        // 4) Verificar ocupacion FIFO antes (9) y despues (11) de CMD_TX_END_CRC
        spi_read_reg(8'h03, st_before);
        spi_cs_n = 1'b0;
        repeat (4) @(posedge clk);
        spi_xfer(8'h0A, r); // CMD_TX_END_CRC -> inyecta 0x29 y 0xB1 en la FIFO
        repeat (4) @(posedge clk);
        spi_cs_n = 1'b1;
        repeat (10) @(posedge clk);
        spi_read_reg(8'h03, st_after);
        $display("[TEST 3] FIFO count     = %0d -> %0d (esperado 9 -> 11)", st_before[4:0], st_after[4:0]);
        if (st_before[4:0] !== 5'd9 || st_after[4:0] !== 5'd11) errors = errors + 1;

        // 5) Leer contadores SEU y MBU (deben estar en 0 sin inyeccion de fallos)
        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h07, mbu_cnt);
        $display("[TEST 4] SEU/MBU count  = %0d / %0d (esperado 0 / 0)", seu_cnt, mbu_cnt);
        if (seu_cnt !== 8'd0 || mbu_cnt !== 8'd0 || seu_detected || mbu_detected)
            errors = errors + 1;

        // 6) Habilitar transmisor CCSDS y esperar a que vacie toda la trama (ASM + 9B + 2B CRC)
        tx_en = 1'b1;
        repeat (200) @(posedge clk);
        $display("[TEST 5] Simbolos TX    = %0d | tx_busy = %0d (esperado >= 120, busy=0)", tx_symbols, tx_busy);
        if (tx_symbols < 120 || tx_busy !== 1'b0) errors = errors + 1;

        if (errors == 0)
            $display("\n>>> RADLINK-130 v3 SIMULACION COMPLETA: PASS (0 errores) <<<");
        else
            $display("\n>>> RADLINK-130 v3 SIMULACION FALLIDA (%0d errores) <<<", errors);

        $finish;
    end
endmodule

`default_nettype wire