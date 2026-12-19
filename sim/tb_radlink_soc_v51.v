`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.1 - Prueba funcional del SoC. Cada falla encontrada en la v5.0 tiene su prueba.
// Correr desde la raiz del repo: ver sim/run_v51.py
module tb_radlink_soc_v51;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;
    always #10 clk = ~clk;

    radlink_soc_v51_top dut (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso), .tx_valid(tx_valid), .tx_c1(tx_c1),
        .tx_c2(tx_c2), .tx_busy(tx_busy), .seu_detected(seu_detected), .mbu_detected(mbu_detected)
    );

`include "sim/ccsds_ref.vh"
`include "sim/spi_host.vh"

    integer errors = 0, tests = 0, sym = 0, bad = 0, first_t = 0, last_t = 0, cyc = 0, maxgap = 0, fout = 0;
    integer i, j, n, f, total, div, seed = 130;
    reg [7:0] v, w;

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (tx_valid === 1'b1) begin
            if (sym >= exp_n || tx_c1 !== exp_c1[sym] || tx_c2 !== exp_c2[sym]) bad = bad + 1;
            if (sym == 0) first_t = cyc;
            else if (cyc - last_t > maxgap) maxgap = cyc - last_t;
            last_t = cyc;
            sym    = sym + 1;
            if (fout != 0) $fwrite(fout, "%b%b\n", tx_c1, tx_c2);
        end
    end

    // Vigilancia permanente: nunca se escribe con la FIFO llena y tx_busy cubre hasta el ultimo simbolo
    integer lost = 0, early = 0, off, flagged = 0, words = 0, starts = 0;
    always @(negedge clk) if (rst_n === 1'b1) begin
        if (dut.fifo_wr_en === 1'b1 && dut.fifo_full === 1'b1) lost = lost + 1;
        if (dut.fifo_wr_en === 1'b1 && dut.fifo_full === 1'b0) begin
            words = words + 1; if (dut.u_fifo.wr_frame_start) starts = starts + 1;
        end
        if (tx_valid === 1'b1 && tx_busy !== 1'b1) early = early + 1;
    end

    task check(input ok, input [8*64-1:0] name);
        begin
            tests = tests + 1;
            if (!ok) errors = errors + 1;
            $display("[%0s] %0s", ok ? "PASS" : "FALLA", name);
        end
    endtask
    task reset_all;
        begin
            rst_n = 0; tx_en = 0; spi_cs_n = 1; spi_sck = 0;
            repeat (8) @(posedge clk); #1 rst_n = 1; repeat (6) @(posedge clk); #1;
            ref_reset; sym = 0; bad = 0; maxgap = 0;
        end
    endtask
    task drain; begin while (tx_busy) @(posedge clk); repeat (12) @(posedge clk); #1; end endtask
    task text9; begin for (i = 0; i < 9; i = i + 1) fr[i] = 8'h31 + i; end endtask

    // Entradas SPI marginales: al azar, una rama captura el valor viejo de la primera etapa
    reg        skew = 0;
    reg  [2:0] old1;
    integer    sk;
    always @(posedge clk) if (skew) begin
        old1 = dut.u_spi.gen_tmr.u_lane_a.sync_1;
        #2;
        sk = $unsigned($random(seed)) % 4;
        case (sk)
            0: dut.u_spi.gen_tmr.u_lane_a.sync_1 = old1;
            1: dut.u_spi.gen_tmr.u_lane_b.sync_1 = old1;
            2: dut.u_spi.gen_tmr.u_lane_c.sync_1 = old1;
            default: ;
        endcase
    end

    initial begin
        // ---- Compatibilidad con v5.0 ----
        reset_all;
        spi_read(8'h06, v);                               check(v == 8'h51, "WHO_AM_I = 0x51");
        text9; spi_frame(9); ref_frame(9);
        spi_read(8'h08, v); spi_read(8'h09, w);           check({v, w} == 16'h29B1, "CRC de 123456789 = 0x29B1");
        spi_read(8'h03, v); spi_cmd(8'h0A); spi_read(8'h03, w);
        check(v[4:0] == 9 && w[4:0] == 11, "END_CRC agrega 2 bytes (9 -> 11)");
        spi_cmd(8'h0C); repeat (30) @(posedge clk);
        spi_read(8'h0B, v); spi_read(8'h04, w);           check(v == 1 && w == 1, "BIST ECC: 1 reparacion, 1 SEU");
        spi_cmd(8'h05); spi_cmd(8'h0D); spi_read(8'h04, v); check(v == 1, "BIST TMR: 1 SEU");
        spi_cmd(8'h05); spi_read(8'h04, v);               check(v == 0, "CLEAR_SEU");
        tx_en = 1; drain;
        check(sym == 120 && bad == 0, "120 simbolos iguales a la referencia");
        check(last_t - first_t == 119, "Con divisor 0: 120 simbolos en 120 ciclos, sin huecos");
        spi_read(8'h0E, v);                               check(v == 0, "Sin avisos en operacion normal");

        // ---- Falla 1: desfase entre ramas en el SPI ----
        reset_all; skew = 1;
        for (i = 0; i < 40; i = i + 1) spi_read(8'h06, v);
        text9; spi_frame(9); ref_frame(9); spi_cmd(8'h0A); tx_en = 1; drain;
        spi_read(8'h04, w); skew = 0;
        check(w == 0 && v == 8'h51 && bad == 0 && sym == 120, "SPI con desfase entre ramas: 0 SEU falsos");

        // ---- Falla 3: desborde avisado y CRC que delata la trama incompleta ----
        reset_all;
        for (i = 0; i < 20; i = i + 1) fr[i] = 8'hA0 + i;
        spi_frame(20);
        spi_read(8'h0E, v); spi_read(8'h08, w);
        check(v == 8'h84, "20 bytes con TX detenido: aviso de desborde y 4 bytes perdidos");
        check(w == (ref_crc(20) >> 8) && ref_crc(20) != ref_crc(16), "El CRC cubre los 20 bytes: la trama cortada se rechaza");
        spi_cmd(8'h05); spi_read(8'h0E, v);               check(v == 0, "CLEAR_SEU limpia los avisos");
        spi_cmd(8'h0A); spi_cmd(8'h01); spi_read(8'h0E, v);
        check(v[5] && v[4], "START con CRC pendiente: aviso");

        // ---- Falla 4: flujo continuo a velocidad fija mientras el host sigue cargando ----
        reset_all;
        spi_write(8'h0F, 8'd11); spi_read(8'h10, v);      check(v == 11, "Divisor: escribe y lee");
        for (i = 0; i < 40; i = i + 1) fr[i] = $random(seed);
        ref_frame(40); tx_en = 1; spi_frame(40); spi_cmd(8'h0A); drain;
        check(sym == 368 && bad == 0, "Trama de 40 bytes por SPI: 368 simbolos correctos");
        check(maxgap == 12 && last_t - first_t == 367*12, "Un simbolo cada 12 ciclos exactos, sin huecos");
        spi_read(8'h0E, v);                               check(v == 0, "Sin aviso de corte");
        reset_all; tx_en = 1; spi_frame(4); drain; spi_read(8'h0E, v);
        check(v[6], "Divisor 0 con host lento: aviso de corte");

        // ---- Falla 5: un evento doble cuenta uno ----
        reset_all; text9; spi_frame(9);
        dut.u_fifo.mem[dut.u_fifo.rd_ptr] = dut.u_fifo.mem[dut.u_fifo.rd_ptr] ^ 14'h0003;
        repeat (3000) @(posedge clk);
        spi_read(8'h07, v);                               check(mbu_detected && v == 0, "MBU en espera: aviso inmediato");
        tx_en = 1; drain; spi_read(8'h07, v);             check(v == 1, "MBU: 1 evento, 1 cuenta");

        // ---- Falla 6: tx_en y rst_n cambian en cualquier momento ----
        reset_all; n = 0;
        for (f = 0; f < 60; f = f + 1) begin
            for (i = 0; i < 4; i = i + 1) fr[i] = $random(seed);
            spi_frame(4); ref_frame(4); spi_cmd(8'h0A);
            @(posedge clk); #($unsigned($random(seed)) % 20) tx_en = 1;
            repeat (3 + $unsigned($random(seed)) % 40) @(posedge clk);
            #($unsigned($random(seed)) % 20) tx_en = 0;
            repeat (20) @(posedge clk); tx_en = 1; drain; tx_en = 0;
        end
        check(bad == 0 && sym == exp_n, "tx_en asincronico: 60 tramas correctas");

        // ---- Fallas que encontro la revision independiente de la v5.1 ----
        n = 0;
        for (f = 0; f < 6; f = f + 1) begin             // rst_n se suelta un ciclo despues en una o dos ramas
            rst_n = 0; repeat (8) @(posedge clk); #1 rst_n = 1; @(posedge clk); #1;
            if (f == 0 || f == 3 || f == 4) dut.u_sync.gen_tmr.u_lane_a.rst_sync[0] = 0;
            if (f == 1 || f == 3 || f == 5) dut.u_sync.gen_tmr.u_lane_b.rst_sync[0] = 0;
            if (f == 2 || f == 4 || f == 5) dut.u_sync.gen_tmr.u_lane_c.rst_sync[0] = 0;
            repeat (10) @(posedge clk); #1; spi_read(8'h04, v); if (v !== 0) n = n + 1;
        end
        check(n == 0, "Reset soltado con desfase entre ramas: 0 SEU falsos");

        reset_all; for (i = 0; i < 5; i = i + 1) fr[i] = 8'h60 + i;
        ref_frame(5); spi_cmd(8'h01);                   // TX_START solo; los datos llegan despues
        spi_open; spi_byte(8'h02, rx_tmp); spi_byte(fr[0], rx_tmp); spi_byte(fr[1], rx_tmp); spi_close;
        spi_open; spi_byte(8'h02, rx_tmp); for (i = 2; i < 5; i = i + 1) spi_byte(fr[i], rx_tmp); spi_close;
        spi_cmd(8'h0A); ref_frame(0); spi_cmd(8'h01); spi_cmd(8'h0A); tx_en = 1; drain;
        check(bad == 0 && sym == exp_n, "TX_START separado de los datos, y trama sin datos");

        n = 0;
        for (off = 800; off < 900; off = off + 1) begin // TX_START alrededor del ciclo en que se escribe el CRC anterior
            reset_all; spi_write(8'h0F, 8'd50); tx_en = 1;
            for (i = 0; i < 18; i = i + 1) fr[i] = $random(seed);
            words = 0; starts = 0; ref_frame(18); spi_frame(18); spi_cmd(8'h0A);
            repeat (off) @(posedge clk); #1;
            spi_open; spi_byte(8'h01, rx_tmp); spi_close; spi_read(8'h0E, w);
            spi_open; spi_byte(8'h02, rx_tmp); for (i = 0; i < 3; i = i + 1) spi_byte(8'hB0 + i, rx_tmp); spi_close;
            spi_cmd(8'h0A); repeat (900) @(posedge clk); #1; spi_read(8'h0E, v);
            if (w[5]) flagged = flagged + 1;
            // rechazada: no entra nada. Aceptada: marca de comienzo, y cada byte entra o queda contado
            if (w[5] ? (words != 20 || starts != 1 || v[3:0] != 3)
                     : (words != 25 - v[3:0] || starts != 2)) n = n + 1;
            if (v[7] != (v[3:0] != 0)) n = n + 1;
            spi_write(8'h0F, 8'd0); drain;
            if (bad != sym - exp_n || sym != 8 * words + 32 * starts) n = n + 1;   // lo que sigue a la primera no tiene referencia
        end
        $display("       100 desfases: %0d tramas rechazadas con aviso, %0d aceptadas", flagged, 100 - flagged);
        check(n == 0 && flagged > 0 && flagged < 100, "Trama nueva sobre un CRC pendiente: se rechaza o entra con ASM");

        // ---- Tramas al azar: largo, divisor, velocidad de SPI y fase al azar ----
        reset_all; spi_jit = 1; total = 0; fout = $fopen("sim/simbolos_v51.txt", "w");
        for (f = 0; f < 200; f = f + 1) begin
            n   = 1 + $unsigned($random(seed)) % 60;
            div = $unsigned($random(seed)) % 24;
            spi_half = 4 + $unsigned($random(seed)) % 4;
            for (i = 0; i < n; i = i + 1) fr[i] = $random(seed);
            spi_write(8'h0F, div);
            ref_frame(n); tx_en = 1; total = total + n;
            // el host mira el estado antes de cada bloque, como haria el firmware
            spi_open; spi_byte(8'h01, rx_tmp);
            for (j = 0; j < n; j = j + 1) begin
                while (dut.u_fifo.count > 14) @(posedge clk);
                #1; spi_byte(fr[j], rx_tmp);
            end
            spi_close; spi_cmd(8'h0A); drain;
        end
        $fclose(fout); fout = 0;
        spi_read(8'h04, v); spi_read(8'h0E, w);
        $display("       200 tramas, %0d bytes, %0d simbolos, %0d distintos", total, sym, bad);
        check(bad == 0 && sym == exp_n, "200 tramas al azar iguales a la referencia");
        check(v == 0 && !w[7] && !w[5], "Sin SEU falsos ni desbordes");

        check(lost == 0 && early == 0, "Sin escrituras con FIFO llena; tx_busy cubre todo");

        $display("\n%0d pruebas, %0d fallas -> %0s", tests, errors, errors ? "FALLA" : "PASS");
        $finish;
    end
endmodule
`default_nettype wire
