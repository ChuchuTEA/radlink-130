`timescale 1ns/1ps
`default_nettype none

module tb_radlink_soc_v5;
    reg  clk      = 1'b0;
    reg  rst_n    = 1'b0;
    reg  tx_en    = 1'b0;
    reg  spi_cs_n = 1'b1;
    reg  spi_sck  = 1'b0;
    reg  spi_mosi = 1'b0;

    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;

    // Reloj de sistema 50 MHz (periodo 20 ns)
    always #10 clk = ~clk;

    radlink_soc_v5_top #(.TMR(1)) dut (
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
    integer scrub_hits = 0;
    integer errors     = 0;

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

    reg [7:0]  r, crc_hi, crc_lo, st_before, st_after, seu_cnt, mbu_cnt, scrub_cnt;
    reg [13:0] orig_code;
    reg [3:0]  bist_slot, mbu_idx;

    initial begin
        $dumpfile("sim/radlink_soc_v5.vcd");
        $dumpvars(0, tb_radlink_soc_v5);

        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // 1) WHO_AM_I -> debe devolver 0x50 en silicio v5.0
        spi_read_reg(8'h06, r);
        $display("[TEST 1]  WHO_AM_I v5.0       = 0x%02X (esperado 0x50)", r);
        if (r !== 8'h50) errors = errors + 1;

        // 2) Enviar payload estandar CCSDS "123456789" (9 bytes) con TX pausado
        spi_cs_n = 1'b0;
        repeat (4) @(posedge clk);
        spi_xfer(8'h01, r); // CMD_TX_START
        spi_xfer("1", r); spi_xfer("2", r); spi_xfer("3", r);
        spi_xfer("4", r); spi_xfer("5", r); spi_xfer("6", r);
        spi_xfer("7", r); spi_xfer("8", r); spi_xfer("9", r);
        repeat (4) @(posedge clk);
        spi_cs_n = 1'b1;
        repeat (6) @(posedge clk);

        // 3) Leer CRC-16-CCITT calculado -> 0x29B1
        spi_read_reg(8'h08, crc_hi);
        spi_read_reg(8'h09, crc_lo);
        $display("[TEST 2]  CRC-16 FECF         = 0x%02X%02X (esperado 0x29B1)", crc_hi, crc_lo);
        if ({crc_hi, crc_lo} !== 16'h29B1) errors = errors + 1;

        // 4) CMD_TX_END_CRC -> FIFO count 9 -> 11 (1 en prefetch + 10 en mem[])
        spi_read_reg(8'h03, st_before);
        spi_cmd_only(8'h0A);
        repeat (6) @(posedge clk);
        spi_read_reg(8'h03, st_after);
        $display("[TEST 3]  FIFO count          = %0d -> %0d (esperado 9 -> 11)", st_before[4:0], st_after[4:0]);
        if (st_before[4:0] !== 5'd9 || st_after[4:0] !== 5'd11) errors = errors + 1;

        // 5) Telemetria limpia inicial (SEU / MBU / SCRUB = 0 / 0 / 0)
        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h07, mbu_cnt);
        spi_read_reg(8'h0B, scrub_cnt);
        $display("[TEST 4]  Telemetria inicial  = SEU:%0d MBU:%0d SCRUB:%0d (esperado 0/0/0)",
                 seu_cnt, mbu_cnt, scrub_cnt);
        if (seu_cnt !== 8'd0 || mbu_cnt !== 8'd0 || scrub_cnt !== 8'd0 || seu_detected || mbu_detected)
            errors = errors + 1;

        // 6) CMD_BIST_INJ_ECC (0x0C) -> inyecta 1-bit flip en ultimo slot valido de mem[]
        //    Verificar reparacion fisica por scrubber pipelined S1/S2 + CMD_READ_SCRUB (0x0B)
        bist_slot  = dut.u_fifo.wr_ptr - 4'd1;
        orig_code  = dut.u_fifo.mem[bist_slot];
        scrub_hits = 0;
        spi_cmd_only(8'h0C); // CMD_BIST_INJ_ECC
        repeat (28) @(posedge clk);

        spi_read_reg(8'h0B, scrub_cnt);
        spi_read_reg(8'h04, seu_cnt);
        $display("[TEST 5]  BIST ECC + Scrubber = mem[%0d]:0x%04X (orig 0x%04X) | scrub_hits=%0d | SCRUB_SPI=%0d | SEU_SPI=%0d",
                 bist_slot, dut.u_fifo.mem[bist_slot], orig_code, scrub_hits, scrub_cnt, seu_cnt);
        if (dut.u_fifo.mem[bist_slot] !== orig_code || scrub_hits < 1 || scrub_cnt < 8'd1 || seu_cnt < 8'd1 || mbu_detected !== 1'b0)
            errors = errors + 1;

        // 7) Limpiar telemetria y probar CMD_BIST_INJ_TMR (0x0D) -> autocuracion SH-TMR + SEU sin SCRUB
        spi_cmd_only(8'h05); // CMD_CLEAR_SEU
        repeat (4) @(posedge clk);
        spi_cmd_only(8'h0D); // CMD_BIST_INJ_TMR
        repeat (6) @(posedge clk);

        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h0B, scrub_cnt);
        spi_read_reg(8'h03, st_after);
        $display("[TEST 6]  BIST TMR 1-ciclo    = count:%0d | laneA:%0d laneB:%0d | SEU_SPI=%0d | SCRUB_SPI=%0d",
                 st_after[4:0],
                 dut.u_fifo.gen_ctrl_tmr.u_lane_a.mem_cnt,
                 dut.u_fifo.gen_ctrl_tmr.u_lane_b.mem_cnt,
                 seu_cnt, scrub_cnt);
        if (st_after[4:0] !== 5'd11 ||
            dut.u_fifo.gen_ctrl_tmr.u_lane_b.mem_cnt !== dut.u_fifo.gen_ctrl_tmr.u_lane_a.mem_cnt ||
            seu_cnt < 8'd1 || scrub_cnt !== 8'd0)
            errors = errors + 1;

        // 8) Full SH-TMR: inyeccion en u_lane_b de CRC, Scrambler, Conv y Telemetria -> autocuracion en 1 ciclo
        @(negedge clk);
        dut.u_crc.gen_tmr.u_lane_b.crc_out            = 16'h0000;
        dut.u_tx.u_scrambler.gen_tmr.u_lane_b.lfsr    = 8'h00;
        dut.u_tx.u_conv.gen_tmr.u_lane_b.shift_reg    = 6'h3F;
        dut.u_telem.gen_tmr.u_lane_b.scrub_count      = 8'hAA;
        #1;
        if (dut.crc_val !== 16'h29B1) errors = errors + 1;
        @(posedge clk);
        #1;
        $display("[TEST 7]  Full SH-TMR 1-ciclo = CRC_B:0x%04X (A:0x%04X) | SCR_B:0x%02X (A:0x%02X) | CONV_B:0x%02X (A:0x%02X)",
                 dut.u_crc.gen_tmr.u_lane_b.crc_out, dut.u_crc.gen_tmr.u_lane_a.crc_out,
                 dut.u_tx.u_scrambler.gen_tmr.u_lane_b.lfsr, dut.u_tx.u_scrambler.gen_tmr.u_lane_a.lfsr,
                 dut.u_tx.u_conv.gen_tmr.u_lane_b.shift_reg, dut.u_tx.u_conv.gen_tmr.u_lane_a.shift_reg);
        if (dut.u_crc.gen_tmr.u_lane_b.crc_out !== dut.u_crc.gen_tmr.u_lane_a.crc_out ||
            dut.u_tx.u_scrambler.gen_tmr.u_lane_b.lfsr !== dut.u_tx.u_scrambler.gen_tmr.u_lane_a.lfsr ||
            dut.u_tx.u_conv.gen_tmr.u_lane_b.shift_reg !== dut.u_tx.u_conv.gen_tmr.u_lane_a.shift_reg ||
            dut.u_telem.gen_tmr.u_lane_b.scrub_count !== dut.u_telem.gen_tmr.u_lane_a.scrub_count)
            errors = errors + 1;

        // 9) Habilitar TX CCSDS y transmitir la trama completa reparada (ASM + 9B + 2B CRC = 120 simbolos)
        tx_en = 1'b1;
        repeat (220) @(posedge clk);
        $display("[TEST 8]  Simbolos TX v5.0    = %0d | tx_busy=%0d (esperado 120, busy=0)", tx_symbols, tx_busy);
        if (tx_symbols !== 120 || tx_busy !== 1'b0) errors = errors + 1;

        // 10) Scrubber inteligente ignora slots vacios (0 falsos positivos en FIFO vacia)
        tx_en = 1'b0;
        repeat (4) @(posedge clk);
        spi_cmd_only(8'h05); // CMD_CLEAR_SEU
        repeat (4) @(posedge clk);
        @(negedge clk);
        dut.u_fifo.mem[5] = dut.u_fifo.mem[5] ^ 14'h0010;
        repeat (26) @(posedge clk);
        spi_read_reg(8'h0B, scrub_cnt);
        spi_read_reg(8'h04, seu_cnt);
        $display("[TEST 9]  Scrubber slot vacio = SCRUB_SPI=%0d SEU_SPI=%0d (esperado 0 / 0)", scrub_cnt, seu_cnt);
        if (scrub_cnt !== 8'd0 || seu_cnt !== 8'd0) errors = errors + 1;

        // 11) Inyeccion MBU 2-bit en slot valido -> deteccion DED sticky + CMD_READ_MBU + CMD_CLEAR_SEU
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
        dut.u_fifo.mem[mbu_idx] = dut.u_fifo.mem[mbu_idx] ^ 14'h0003; // 2-bit MBU en mem[] valido
        repeat (24) @(posedge clk);

        spi_read_reg(8'h07, mbu_cnt);
        $display("[TEST 10] MBU 2-bit DED       = mbu_detected=%0d | MBU_SPI=%0d (esperado 1, >=1)",
                 mbu_detected, mbu_cnt);
        if (mbu_detected !== 1'b1 || mbu_cnt < 8'd1) errors = errors + 1;

        // Drenar FIFO y limpiar todos los contadores
        tx_en = 1'b1;
        repeat (100) @(posedge clk);
        spi_cmd_only(8'h05);
        repeat (4) @(posedge clk);
        spi_read_reg(8'h04, seu_cnt);
        spi_read_reg(8'h07, mbu_cnt);
        spi_read_reg(8'h0B, scrub_cnt);
        $display("[TEST 11] Post CMD_CLEAR_SEU  = SEU:%0d MBU:%0d SCRUB:%0d mbu_pin:%0d (esperado 0/0/0/0)",
                 seu_cnt, mbu_cnt, scrub_cnt, mbu_detected);
        if (seu_cnt !== 8'd0 || mbu_cnt !== 8'd0 || scrub_cnt !== 8'd0 || mbu_detected !== 1'b0)
            errors = errors + 1;

        if (errors == 0)
            $display("\n>>> RADLINK-130 v5.0 SIMULACION COMPLETA: PASS (0 errores) <<<");
        else
            $display("\n>>> RADLINK-130 v5.0 SIMULACION FALLIDA (%0d errores) <<<", errors);

        $finish;
    end
endmodule

`default_nettype wire
