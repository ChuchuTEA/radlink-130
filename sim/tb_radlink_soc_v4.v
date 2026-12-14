`timescale 1ns/1ps
`default_nettype none

module tb_radlink_soc_v4;
    reg  clk      = 1'b0;
    reg  rst_n    = 1'b0;
    reg  tx_en    = 1'b0;
    reg  spi_cs_n = 1'b1;
    reg  spi_sck  = 1'b0;
    reg  spi_mosi = 1'b0;

    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;

    // Reloj de sistema 50 MHz (periodo 20 ns)
    always #10 clk = ~clk;

    radlink_soc_v4_top #(.TMR(1)) dut (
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

    integer tx_symbols  = 0;
    integer scrub_hits  = 0;
    integer errors      = 0;

    always @(posedge clk) begin
        if (rst_n && tx_valid)
            tx_symbols = tx_symbols + 1;
        if (rst_n && dut.u_fifo.scrub_fixed)
            scrub_hits = scrub_hits + 1;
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

    task spi_cmd_only(input [7:0] cmd);
        reg [7:0] dummy;
        begin
            spi_cs_n = 1'b0;
            repeat (4) @(posedge clk);
            spi_xfer(cmd, dummy);
            repeat (4) @(posedge clk);
            spi_cs_n = 1'b1;
            repeat (6) @(posedge clk);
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

    reg [7:0]  r, crc_hi, crc_lo, st_before, st_after, st_seu, seu_cnt, mbu_cnt;
    reg [13:0] orig_code;
    reg [3:0]  mbu_idx;
    reg [4:0]  cnt_saved;
    reg [7:0]  telem_saved;
    integer    k;

    initial begin
        $dumpfile("sim/radlink_soc_v4.vcd");
        $dumpvars(0, tb_radlink_soc_v4);

        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // 1) WHO_AM_I -> debe devolver 0x30
        spi_read_reg(8'h06, r);
        $display("[TEST 1] WHO_AM_I            = 0x%02X (esperado 0x30)", r);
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
        $display("[TEST 2] CRC-16 FECF         = 0x%02X%02X (esperado 0x29B1)", crc_hi, crc_lo);
        if ({crc_hi, crc_lo} !== 16'h29B1) errors = errors + 1;

        // 4) Verificar ocupacion FIFO antes (9) y despues (11) de CMD_TX_END_CRC
        spi_read_reg(8'h03, st_before);
        spi_cmd_only(8'h0A); // CMD_TX_END_CRC -> inyecta 0x29 y 0xB1 en la FIFO
        repeat (6) @(posedge clk);
        spi_read_reg(8'h03, st_after);
        $display("[TEST 3] FIFO count          = %0d -> %0d (esperado 9 -> 11)", st_before[4:0], st_after[4:0]);
        if (st_before[4:0] !== 5'd9 || st_after[4:0] !== 5'd11) errors = errors + 1;

        // 5) Verificar telemetria limpia antes de inyectar fallos
        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h07, mbu_cnt);
        $display("[TEST 4] Telemetria inicial  = SEU:%0d MBU:%0d (esperado 0 / 0)", seu_cnt, mbu_cnt);
        if (seu_cnt !== 8'd0 || mbu_cnt !== 8'd0 || seu_detected || mbu_detected)
            errors = errors + 1;

        // 6) Inyeccion de 1-bit flip en ECC mem[3] -> verificar Scrubber Activo + Telemetria SPI
        @(negedge clk);
        orig_code = dut.u_fifo.mem[3];
        scrub_hits = 0;
        dut.u_fifo.mem[3] = orig_code ^ 14'h0020; // flip bit 5
        repeat (20) @(posedge clk); // barrido completo de los 16 slots

        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h03, st_seu);
        $display("[TEST 5] ECC Scrubber 1-bit  = mem[3]:0x%04X (orig 0x%04X) | scrub_hits=%0d | SEU_SPI=%0d | st[5]=%0d",
                 dut.u_fifo.mem[3], orig_code, scrub_hits, seu_cnt, st_seu[5]);
        if (dut.u_fifo.mem[3] !== orig_code || scrub_hits < 1 || seu_cnt < 8'd1 || st_seu[5] !== 1'b1 || mbu_detected !== 1'b0)
            errors = errors + 1;

        // 7) Limpiar telemetria con CMD_CLEAR_SEU y verificar reseteo
        spi_cmd_only(8'h05);
        spi_read_reg(8'h04, seu_cnt);
        if (seu_cnt !== 8'd0) errors = errors + 1;

        // 8) Inyeccion de fallo en control SH-TMR de FIFO (u_lane_b.cnt) -> enmascaramiento + autocuracion en 1 ciclo
        @(negedge clk);
        cnt_saved = dut.u_fifo.gen_ctrl_tmr.u_lane_a.cnt;
        dut.u_fifo.gen_ctrl_tmr.u_lane_b.cnt = cnt_saved ^ 5'b00100;
        #1;
        if (dut.u_fifo.count !== cnt_saved || dut.u_fifo.ctrl_seu !== 1'b1) begin
            $display("ERROR [TEST 6]: Fallo enmascaramiento SH-TMR FIFO (count=%0d, ctrl_seu=%0d)",
                     dut.u_fifo.count, dut.u_fifo.ctrl_seu);
            errors = errors + 1;
        end
        @(posedge clk);
        #1;
        $display("[TEST 6] FIFO SH-TMR 1-ciclo = laneA:%0d laneB:%0d laneC:%0d | ctrl_seu=%0d (esperado iguales, 0)",
                 dut.u_fifo.gen_ctrl_tmr.u_lane_a.cnt,
                 dut.u_fifo.gen_ctrl_tmr.u_lane_b.cnt,
                 dut.u_fifo.gen_ctrl_tmr.u_lane_c.cnt,
                 dut.u_fifo.ctrl_seu);
        if (dut.u_fifo.gen_ctrl_tmr.u_lane_b.cnt !== dut.u_fifo.gen_ctrl_tmr.u_lane_a.cnt ||
            dut.u_fifo.ctrl_seu !== 1'b0)
            errors = errors + 1;

        spi_read_reg(8'h04, seu_cnt);
        if (seu_cnt < 8'd1) errors = errors + 1;

        // 9) Inyeccion de fallo en Telemetria SH-TMR (u_lane_b.seu_count) -> autocuracion en 1 ciclo
        @(negedge clk);
        telem_saved = dut.u_telem.gen_tmr.u_lane_a.seu_count;
        dut.u_telem.gen_tmr.u_lane_b.seu_count = telem_saved ^ 8'h40;
        #1;
        if (dut.u_telem.seu_count !== telem_saved || seu_detected !== 1'b1) begin
            $display("ERROR [TEST 7]: Fallo enmascaramiento SH-TMR Telemetria");
            errors = errors + 1;
        end
        @(posedge clk);
        #1;
        $display("[TEST 7] Telem SH-TMR 1-ciclo= laneA:%0d laneB:%0d laneC:%0d (esperado iguales)",
                 dut.u_telem.gen_tmr.u_lane_a.seu_count,
                 dut.u_telem.gen_tmr.u_lane_b.seu_count,
                 dut.u_telem.gen_tmr.u_lane_c.seu_count);
        if (dut.u_telem.gen_tmr.u_lane_b.seu_count !== dut.u_telem.gen_tmr.u_lane_a.seu_count)
            errors = errors + 1;

        // 10) Habilitar TX CCSDS y transmitir la trama reparada completa (ASM + 9B + 2B CRC)
        tx_en = 1'b1;
        repeat (220) @(posedge clk);
        $display("[TEST 8] Simbolos TX v4      = %0d | tx_busy=%0d (esperado >= 120, busy=0)", tx_symbols, tx_busy);
        if (tx_symbols < 120 || tx_busy !== 1'b0) errors = errors + 1;

        // 11) Inyeccion de MBU (2 bits en slot de lectura) -> deteccion DED sticky + CMD_READ_MBU + CLEAR
        tx_en = 1'b0;
        repeat (4) @(posedge clk);
        spi_cs_n = 1'b0;
        repeat (4) @(posedge clk);
        spi_xfer(8'h01, r);
        spi_xfer(8'hA5, r);
        spi_xfer(8'h5A, r);
        repeat (4) @(posedge clk);
        spi_cs_n = 1'b1;
        repeat (6) @(posedge clk);

        @(negedge clk);
        mbu_idx = dut.u_fifo.rd_ptr;
        dut.u_fifo.mem[mbu_idx] = dut.u_fifo.mem[mbu_idx] ^ 14'h0003; // 2-bit flip (MBU)
        repeat (4) @(posedge clk);

        spi_read_reg(8'h07, mbu_cnt);
        $display("[TEST 9] MBU 2-bit DED       = mbu_detected=%0d | MBU_SPI=%0d (esperado 1, >=1)",
                 mbu_detected, mbu_cnt);
        if (mbu_detected !== 1'b1 || mbu_cnt < 8'd1) errors = errors + 1;

        // Drenar FIFO y limpiar flags SEU/MBU via CMD_CLEAR_SEU
        tx_en = 1'b1;
        repeat (100) @(posedge clk);
        spi_cmd_only(8'h05);
        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h07, mbu_cnt);
        $display("[TEST 10] Post CMD_CLEAR_SEU = SEU:%0d MBU:%0d mbu_pin:%0d (esperado 0 / 0 / 0)",
                 seu_cnt, mbu_cnt, mbu_detected);
        if (seu_cnt !== 8'd0 || mbu_cnt !== 8'd0 || mbu_detected !== 1'b0)
            errors = errors + 1;

        if (errors == 0)
            $display("\n>>> RADLINK-130 v4 SIMULACION COMPLETA: PASS (0 errores) <<<");
        else
            $display("\n>>> RADLINK-130 v4 SIMULACION FALLIDA (%0d errores) <<<", errors);

        $finish;
    end
endmodule

`default_nettype wire
