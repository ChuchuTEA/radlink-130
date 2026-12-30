`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.4 - Functional test of the whole chip. Everything that v5.3 passes, plus what is new.
// Run from the root of the repository: see sim/run_v54.py
module tb_radlink_soc_v54;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;
    always #10 clk = ~clk;

    radlink_soc_v54_top dut (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso), .tx_valid(tx_valid), .tx_c1(tx_c1),
        .tx_c2(tx_c2), .tx_busy(tx_busy), .seu_detected(seu_detected), .mbu_detected(mbu_detected)
    );

`include "sim/ccsds_ref.vh"
`include "sim/spi_host_v54.vh"
`include "sim/seu_sites_v54.vh"

    integer errors = 0, tests = 0, sym = 0, bad = 0, first_t = 0, last_t = 0, cyc = 0, maxgap = 0, fout = 0;
    integer k5, chisp, i, j, n, f, total, div, seed = 130;
    reg [7:0] v, w;
    reg parar;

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
    integer lost = 0, early = 0, late = 0, off, flagged = 0, words = 0, starts = 0;
    reg     was_busy = 0, was_valid = 0;
    always @(negedge clk) if (rst_n === 1'b1) begin
        if (dut.u_lane_a.wr_en === 1'b1 && dut.u_lane_a.full === 1'b1) lost = lost + 1;
        if (dut.u_lane_a.wr_en === 1'b1 && dut.u_lane_a.full === 1'b0) begin
            words = words + 1; if (dut.u_lane_a.wr_fs) starts = starts + 1;
        end
        if (tx_valid === 1'b1 && tx_busy !== 1'b1) early = early + 1;
    end

    always @(negedge clk) begin                                         // it falls one cycle after the last symbol, no more
        if (rst_n === 1'b1 && was_busy === 1'b1 && tx_busy === 1'b0 && was_valid !== 1'b1) late = late + 1;
        was_busy = tx_busy && rst_n; was_valid = tx_valid;
    end

    task check(input ok, input [8*64-1:0] name);
        begin
            tests = tests + 1;
            if (!ok) errors = errors + 1;
            $display("[%0s] %0s", ok ? "PASS" : "FALLA", name);
            if (!ok && $test$plusargs("corta")) $finish;     // para los mutantes: alcanza con la primera falla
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

    task golpe_doble(input [3:0] a);
        begin
            dut.u_mem.gen_col[0].u_col.mem[a] = ~dut.u_mem.gen_col[0].u_col.mem[a];
            dut.u_mem.gen_col[1].u_col.mem[a] = ~dut.u_mem.gen_col[1].u_col.mem[a];
        end
    endtask

    task tres_tramas;                   // 3 bytes + CRC cada una: palabras 0-4, 5-9 y 10-14
        for (f = 0; f < 3; f = f + 1) begin
            for (i = 0; i < 3; i = i + 1) fr[i] = f * 16 + i;
            spi_frame(3); spi_cmd(CLOSE);
        end
    endtask

    // Pins that change right at the clock edge: at random, each sampler reads each pin as it was one cycle before. With `step`, the host goes in step
    // with the clock of the chip, and it is always the same sampler, `first`, that reads each change before the other two
    reg        skew = 0, step = 0;
    integer    first = 0;
    reg  [4:0] was, late_a, late_b, late_c;
    always @(posedge clk) begin
        late_a = was; was = dut.pins; late_b = late_a; late_c = late_a;
        #2;
        if (skew) begin
            {late_a, late_b, late_c} = {3{late_a ^ was}} & (step ? ~(15'h7C00 >> 5 * first) : $random(seed));     // the pins that moved, and who sees them late
            dut.u_smp_a.s0         = was ^ late_a;
            dut.gen_tmr.u_smp_b.s0 = was ^ late_b;
            dut.gen_tmr.u_smp_c.s0 = was ^ late_c;
        end
    end

    initial begin
        if (!$test$plusargs("nuevo")) old_ones;             // con +nuevo, solo lo que agrega la v5.4
        new_ones;
        check(lost == 0 && early == 0, "Sin escrituras con FIFO llena; tx_busy cubre todo");
        $display("\n%0d pruebas, %0d fallas -> %0s", tests, errors, errors ? "FALLA" : "PASS");
        $finish;
    end

    task old_ones; begin
        // ---- Compatibilidad con v5.0 ----
        // The self-test of the code spoils one bit, and no more. In words of zeros a second one would be seen
        reset_all; for (i = 0; i < 12; i = i + 1) fr[i] = 8'h00; spi_frame(12); n = 0;
        for (j = 1; j < 5; j = j + 1) begin
            spi_cmd(BIST_ECC); repeat (140) @(posedge clk); spi_read(SCRUBS, v); spi_read(MBUS, w); if (v != j || w != 0) n = n + 1;
        end
        reset_all;
        spi_read(WHO, v);                               check(v == 8'h54, "WHO_AM_I = 0x54");
        text9; spi_frame(9); ref_frame(9);
        spi_read(CRC_HI, v); spi_read(CRC_LO, w);           check({v, w} == 16'h29B1, "CRC de 123456789 = 0x29B1");
        spi_read(STATUS, v); spi_cmd(CLOSE); spi_read(STATUS, w);
        check(v[4:0] == 9 && w[4:0] == 11, "END_CRC agrega 2 bytes (9 -> 11)");
        spi_cmd(BIST_ECC); repeat (140) @(posedge clk);
        spi_read(SCRUBS, v); spi_read(SEUS, w);           check(v == 1 && w == 1 && n == 0, "BIST ECC: 1 reparacion, 1 SEU");
        spi_cmd(CLEAR); spi_cmd(BIST_TMR); spi_read(SEUS, v); check(v == 1, "BIST TMR: 1 SEU");
        spi_cmd(CLEAR); spi_read(SEUS, v);               check(v == 0, "CLEAR_SEU");
        tx_en = 1; drain;
        check(sym == 120 && bad == 0, "120 simbolos iguales a la referencia");
        check(last_t - first_t == 119, "Con divisor 0: 120 simbolos en 120 ciclos, sin huecos");
        spi_read(FLAGS, v);                               check(v == 0, "Sin avisos en operacion normal");

        // ---- Falla 1: desfase entre ramas en el SPI ----
        reset_all; skew = 1;
        for (i = 0; i < 40; i = i + 1) spi_read(WHO, v);
        text9; spi_frame(9); ref_frame(9); spi_cmd(CLOSE); tx_en = 1; drain;
        spi_read(SEUS, w); skew = 0;
        check(w == 0 && v == 8'h54 && bad == 0 && sym == 120, "SPI con desfase entre ramas: 0 SEU falsos");

        // ---- Falla 3: desborde avisado y CRC que delata la trama incompleta ----
        reset_all;
        for (i = 0; i < 20; i = i + 1) fr[i] = 8'hA0 + i;
        spi_frame(20);
        spi_read(FLAGS, v); spi_read(CRC_HI, w);
        check(v == 8'h84, "20 bytes con TX detenido: aviso de desborde y 4 bytes perdidos");
        check(w == (ref_crc(20) >> 8) && ref_crc(20) != ref_crc(16), "El CRC cubre los 20 bytes: la trama cortada se rechaza");
        spi_cmd(CLEAR); spi_read(FLAGS, v);               check(v == 0, "CLEAR_SEU limpia los avisos");
        spi_cmd(CLOSE); spi_cmd(START); spi_read(FLAGS, v);
        check(v[5] && v[4], "START con CRC pendiente: aviso");

        // ---- Falla 4: flujo continuo a velocidad fija mientras el host sigue cargando ----
        reset_all;
        spi_write(SET_DIV, 8'd11); spi_read(GET_DIV, v);      check(v == 11, "Divisor: escribe y lee");
        for (i = 0; i < 40; i = i + 1) fr[i] = $random(seed);
        ref_frame(40); tx_en = 1; spi_frame(40); spi_cmd(CLOSE); drain;
        check(sym == 368 && bad == 0, "Trama de 40 bytes por SPI: 368 simbolos correctos");
        check(maxgap == 12 && last_t - first_t == 367*12, "Un simbolo cada 12 ciclos exactos, sin huecos");
        spi_read(FLAGS, v);                               check(v == 0, "Sin aviso de corte");
        reset_all; tx_en = 1; spi_frame(4); drain; spi_read(FLAGS, v);
        check(v[6], "Divisor 0 con host lento: aviso de corte");

        // ---- Falla 5: un evento doble cuenta uno ----
        reset_all; text9; spi_frame(9);
        golpe_doble(dut.u_lane_a.u_fifo.rd_ptr);
        repeat (3000) @(posedge clk);
        spi_read(MBUS, v);                               check(mbu_detected && v == 0, "MBU en espera: aviso inmediato");
        tx_en = 1; drain; spi_read(MBUS, v);             check(v == 1, "MBU: 1 evento, 1 cuenta");

        // An error of 1 bit counts once, whether the exit or the scrubber repairs it: the 64 phases of the scrubber
        // against 14 positions of the hit, before, during and after the word goes out
        n = 0;
        for (off = 0; off < 64 * 14; off = off + 1) begin
            spi_half = 3; reset_all; text9; ref_frame(9); spi_frame(9); spi_cmd(CLOSE); spi_half = 5;
            @(posedge clk); while (dut.u_lane_a.u_fifo.scrub_ptr != (off / 14) / 4 || dut.u_lane_a.u_fifo.phase != (off / 14) % 4) @(posedge clk); #1;
            tx_en = 1; repeat (off % 14) @(posedge clk); #1;
            i = (dut.u_lane_a.u_fifo.rd_ptr + 1) % 16;      // the word after the next one: it is still in the memory
            dut.u_mem.gen_col[5].u_col.mem[i] = ~dut.u_mem.gen_col[5].u_col.mem[i]; drain;
            spi_read(SEUS, v); if (bad != 0 || sym != exp_n || v != 1) n = n + 1;
        end
        check(n == 0, "1 wrong bit, 896 phases: one count, output intact");

        // The same with words going in and out all the time, so that new words cancel repairs: nothing is lost, and no
        // repair lands on a word that has just been written
        reset_all; spi_write(SET_DIV, 8'd3); n = 0; parar = 0;
        for (i = 0; i < 60; i = i + 1) fr[i] = $random(seed);
        ref_frame(60); tx_en = 1;
        fork
            begin spi_frame(60); spi_cmd(CLOSE); while (tx_busy) @(posedge clk); parar = 1; end
            while (!parar) begin
                repeat (97 + $unsigned($random(seed)) % 60) @(posedge clk); #1;
                k5 = $unsigned($random(seed)) % 16;
                dut.u_mem.gen_col[9].u_col.mem[k5] = ~dut.u_mem.gen_col[9].u_col.mem[k5]; n = n + 1;
            end
        join
        repeat (12) @(posedge clk); #1; spi_read(MBUS, v);
        check(bad == 0 && sym == exp_n && v == 0 && !mbu_detected, "Hits while words go in and out: output intact, no false MBU");

        // After reset every word of the memory is a valid one, whatever it held before
        for (i = 0; i < 16; i = i + 1) begin dut.u_mem.gen_col[0].u_col.mem[i] = $random(seed); dut.u_mem.gen_col[7].u_col.mem[i] = $random(seed); end
        reset_all;
        check(dut.u_mem.gen_col[0].u_col.mem == 16'd0 && dut.u_mem.gen_col[7].u_col.mem == 16'd0, "Reset clears the memory");

        // ---- Falla 6: tx_en y rst_n cambian en cualquier momento ----
        reset_all; n = 0;
        for (f = 0; f < 60; f = f + 1) begin
            for (i = 0; i < 4; i = i + 1) fr[i] = $random(seed);
            spi_frame(4); ref_frame(4); spi_cmd(CLOSE);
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
            if (f == 0 || f == 3 || f == 4) dut.u_smp_a.s0[4] = 0;
            if (f == 1 || f == 3 || f == 5) dut.gen_tmr.u_smp_b.s0[4] = 0;
            if (f == 2 || f == 4 || f == 5) dut.gen_tmr.u_smp_c.s0[4] = 0;
            repeat (10) @(posedge clk); #1; spi_read(SEUS, v); if (v !== 0) n = n + 1;
        end
        check(n == 0, "Reset soltado con desfase entre ramas: 0 SEU falsos");

        reset_all; for (i = 0; i < 5; i = i + 1) fr[i] = 8'h60 + i;
        ref_frame(5); spi_cmd(START);                   // TX_START solo; los datos llegan despues
        spi_open; spi_byte(CONT, rx_tmp); spi_byte(fr[0], rx_tmp); spi_byte(fr[1], rx_tmp); spi_close;
        spi_open; spi_byte(CONT, rx_tmp); for (i = 2; i < 5; i = i + 1) spi_byte(fr[i], rx_tmp); spi_close;
        spi_cmd(CLOSE); ref_frame(0); spi_cmd(START); spi_cmd(CLOSE); tx_en = 1; drain;
        check(bad == 0 && sym == exp_n, "TX_START separado de los datos, y trama sin datos");

        n = 0;
        for (off = 800; off < 900; off = off + 1) begin // TX_START alrededor del ciclo en que se escribe el CRC anterior
            reset_all; spi_write(SET_DIV, 8'd50); tx_en = 1;
            for (i = 0; i < 18; i = i + 1) fr[i] = $random(seed);
            words = 0; starts = 0; ref_frame(18); spi_frame(18); spi_cmd(CLOSE);
            repeat (off) @(posedge clk); #1;
            spi_open; spi_byte(START, rx_tmp); spi_close; spi_read(FLAGS, w);
            spi_open; spi_byte(CONT, rx_tmp); for (i = 0; i < 3; i = i + 1) spi_byte(8'hB0 + i, rx_tmp); spi_close;
            spi_cmd(CLOSE); repeat (900) @(posedge clk); #1; spi_read(FLAGS, v);
            if (w[5]) flagged = flagged + 1;
            // rechazada: no entra nada. Aceptada: marca de comienzo, y cada byte entra o queda contado
            if (w[5] ? (words != 20 || starts != 1 || v[3:0] != 3)
                     : (words != 25 - v[3:0] || starts != 2)) n = n + 1;
            if (v[7] != (v[3:0] != 0)) n = n + 1;
            spi_write(SET_DIV, 8'd0); drain;
            if (bad != sym - exp_n || sym != 8 * words + 32 * starts) n = n + 1;   // lo que sigue a la primera no tiene referencia
        end
        $display("       100 desfases: %0d tramas rechazadas con aviso, %0d aceptadas", flagged, 100 - flagged);
        check(n == 0 && flagged > 0 && flagged < 100, "Trama nueva sobre un CRC pendiente: se rechaza o entra con ASM");

        // ---- Tramas al azar: largo, divisor, velocidad de SPI y fase al azar ----
        reset_all; spi_jit = 1; total = 0; fout = $fopen("sim/simbolos_v54.txt", "w");
        for (f = 0; f < 200; f = f + 1) begin
            n   = 1 + $unsigned($random(seed)) % 60;
            div = $unsigned($random(seed)) % 24;
            spi_half = 6 + $unsigned($random(seed)) % 4;
            for (i = 0; i < n; i = i + 1) fr[i] = $random(seed);
            spi_write(SET_DIV, div);
            ref_frame(n); tx_en = 1; total = total + n;
            // el host mira el estado antes de cada bloque, como haria el firmware
            spi_open; spi_byte(START, rx_tmp);
            for (j = 0; j < n; j = j + 1) begin
                while (dut.u_lane_a.count > 14) @(posedge clk);
                #1; spi_byte(fr[j], rx_tmp);
            end
            spi_close; spi_cmd(CLOSE); drain;
        end
        $fclose(fout); fout = 0;
        spi_read(SEUS, v); spi_read(FLAGS, w);
        $display("       200 tramas, %0d bytes, %0d simbolos, %0d distintos", total, sym, bad);
        check(bad == 0 && sym == exp_n, "200 tramas al azar iguales a la referencia");
        check(v == 0 && !w[7] && !w[5], "Sin SEU falsos ni desbordes");
        check(late == 0, "tx_busy falls one cycle after the last symbol, every time");

        // ---- Filtro de pines ----
        // Uno cada 7 ciclos: aislados, como los que deja una particula. Primero cargando; despues cargando,
        // transmitiendo y leyendo a la vez. Un pin con ruido llega hasta un ciclo tarde: la lectura va a f_clk/14
        for (k5 = 0; k5 < 2; k5 = k5 + 1) begin
            reset_all; n = 0; chisp = 0; spi_half = k5 ? 7 : 5; spi_write(SET_DIV, k5 ? 8'd23 : 8'd3); tx_en = k5;
            for (f = 0; f < 16; f = f + 1) begin
                for (i = 0; i < 9; i = i + 1) fr[i] = $random(seed);
                ref_frame(9); parar = 0;
                fork
                    begin
                        spi_frame(9); spi_cmd(CLOSE);
                        if (k5) begin
                            for (j = 0; j < 6; j = j + 1) begin spi_read(WHO, v); if (v != 8'h54) n = n + 1; end
                            while (tx_busy) @(posedge clk);
                        end
                        parar = 1;
                    end
                    while (!parar) begin
                        @(negedge clk);
                        case ($unsigned($random(seed)) % 5)
                            0: force   dut.pins[0] = ~spi_mosi;
                            1: force   dut.pins[1] = ~spi_sck;
                            2: force   dut.pins[2] = ~spi_cs_n;
                            3: force   dut.pins[3] = ~tx_en;
                            default: force dut.pins[4] = ~rst_n;
                        endcase
                        @(posedge clk); #3 release dut.pins; chisp = chisp + 1;
                        repeat (6) @(posedge clk);
                    end
                join
                #1 tx_en = 1; drain; tx_en = k5;
            end
            spi_read(SEUS, v); spi_read(FRAMES, w);
            $display("       %0d chispazos", chisp);
            check(bad == 0 && sym == exp_n && n == 0, k5 ? "Chispazos en los pines al cargar, transmitir y leer: sin efecto" : "Chispazos en los pines al cargar: sin efecto");
            check(v == 0 && w == 8'h00, "Los chispazos filtrados no cuentan como SEU ni danan tramas");
        end
        spi_half = 5;

        // ---- Cuenta de tramas enviadas y danadas ----
        reset_all; tx_en = 1; n = 0;
        for (f = 0; f < 20; f = f + 1) begin text9; spi_write(SET_DIV, 8'd11); spi_frame(9); spi_cmd(CLOSE); drain; end
        spi_read(FRAMES, v);                               check(v == 8'h04, "20 tramas: cuenta 4 (modulo 16), 0 danadas");
        spi_cmd(CLEAR); spi_read(FRAMES, v);               check(v == 8'h00, "CLEAR_SEU pone en cero la cuenta de tramas");
        // Una palabra irrecuperable en la segunda de tres tramas cargadas juntas: cuenta solo esa
        reset_all; spi_write(SET_DIV, 8'd2);
        for (f = 0; f < 3; f = f + 1) begin for (i = 0; i < 3; i = i + 1) fr[i] = f * 16 + i; spi_frame(3); spi_cmd(CLOSE); end
        golpe_doble(4'd7); golpe_doble(4'd8); tx_en = 1; drain;
        spi_read(FRAMES, v); spi_read(MBUS, w);           check(v == 8'h13 && w == 2, "Trama con 2 palabras danadas: 1 trama, 2 MBU");
        // Trama cortada por falta de datos
        reset_all; tx_en = 1; spi_frame(4); drain; text9; spi_write(SET_DIV, 8'd11); spi_frame(9); spi_cmd(CLOSE); drain;
        spi_read(FRAMES, v);                               check(v == 8'h12, "Trama cortada: cuenta 1; la siguiente sana no");
        // Dos tramas danadas de tres: cada una cuenta, y la sana no
        reset_all; spi_write(SET_DIV, 8'd2); tres_tramas; golpe_doble(4'd1); golpe_doble(4'd11); tx_en = 1; drain;
        spi_read(FRAMES, v);                               check(v == 8'h23, "Dos tramas danadas de tres: cuenta 2");

        // Pulso en el voto final de cada pin de salida, el unico que no se puede triplicar: no se evita, se avisa.
        // Tres tramas pegadas de 72 simbolos, la primera ya danada: en la primera no suma; en la segunda, si
        n = 0;
        for (k5 = 0; k5 < 3; k5 = k5 + 1) for (off = 1; off <= 144; off = off + (off > 66 && off < 78 ? 1 : 11)) begin
            reset_all; tres_tramas; golpe_doble(4'd1); tx_en = 1;
            while (!(sym == off - 1 && tx_valid === 1'b1)) begin @(negedge clk); #1; end
            case (k5)
                0: force   tx_valid = 1'b0;
                1: force   tx_c1 = ~dut.pad_a[4];
                default: force tx_c2 = ~dut.pad_a[3];
            endcase
            @(posedge clk); #2 release tx_valid; release tx_c1; release tx_c2; drain;
            spi_read(FRAMES, v); spi_read(SEUS, w);
            if (v != (off <= 72 ? 8'h13 : 8'h23) || w != 1) begin n = n + 1; $display("       pin %0d simbolo %0d: %h SEU %0d", k5, off, v, w); end
        end
        check(n == 0, "Pulso en tx_valid, c1 o c2: avisado en la trama que corresponde");
        reset_all; tres_tramas; spi_write(SET_DIV, 8'd11); tx_en = 1; while (sym < 40) @(posedge clk); repeat (4) @(posedge clk); @(negedge clk);
        n = (tx_valid !== 1'b0); force tx_c1 = ~dut.pad_a[4]; @(posedge clk); #2 release tx_c1; drain;
        spi_read(FRAMES, v);                               check(n == 0 && v == 8'h03, "Pulso en c1 entre dos simbolos: no marca la trama");

        // ---- New in v5.3: each part has its own clock ----
        // The clock of one part stops, or jumps at random, during a whole frame of 9 bytes. The other parts do not notice
        n = 0;
        for (k5 = 0; k5 < N_PARTS; k5 = k5 + 1) for (j = 0; j < 3; j = j + 1) begin
            reset_all; spi_write(SET_DIV, 8'd4); for (i = 0; i < 9; i = i + 1) fr[i] = $random(seed); ref_frame(9);
            @(negedge clk); #1 bad_ck = (j == 1); take_clock(k5); parar = 0;
            tx_en = 1;
            fork
                begin spi_frame(9); spi_cmd(CLOSE); while (tx_busy) @(posedge clk); parar = 1; end
                while (!parar) begin #(3 + $unsigned($random(seed)) % 7); if (j == 2 && $time % 10 != 0) bad_ck = ~bad_ck; end
            join
            @(negedge clk); #1 give_clock(k5); repeat (60) @(posedge clk); #1;
            if (bad != 0 || sym != exp_n || mbu_detected || (|dut.dis)) begin n = n + 1; $display("       part %0d case %0d: %0d wrong of %0d", k5, j, bad, sym); end
        end
        check(n == 0, "Clock of any part stopped or wild for a whole frame: output intact");

        // A clock that jumps in two parts at once is more than what is promised. It has to be seen, or this test proves nothing
        reset_all; spi_write(SET_DIV, 8'd4); ref_frame(9); @(negedge clk); #1 bad_ck = 0; take_clock(0); take_clock(1);
        tx_en = 1; spi_frame(9); spi_cmd(CLOSE); repeat (2000) @(posedge clk);
        check(sym != exp_n, "Clock of two lanes stopped: the frame does not go out (control)");
        @(negedge clk); #1 give_clock(0); give_clock(1);

    end endtask

    task new_ones; begin
        // ---- New in v5.4 ----
        // A command with one wrong bit does nothing: the 17 commands, each of the 8 bits, in the middle of loading a frame
        n = 0;
        for (k5 = 1; k5 < 18; k5 = k5 + 1) for (j = 0; j < 8; j = j + 1) begin
            reset_all; spi_write(SET_DIV, 8'd2); for (i = 0; i < 6; i = i + 1) fr[i] = $random(seed);
            ref_frame(6); spi_open; spi_byte(START, rx_tmp); for (i = 0; i < 3; i = i + 1) spi_byte(fr[i], rx_tmp); spi_close;
            v = {^k5[6:0], k5[6:0]} ^ (8'd1 << j);
            spi_half = 7; spi_open; spi_byte(v, rx_tmp); spi_byte(8'h5A, v); spi_byte(8'hC3, w); spi_close; spi_half = 5;
            if (v !== 8'h00 || w !== 8'h00) n = n + 1;
            spi_open; spi_byte(CONT, rx_tmp); for (i = 3; i < 6; i = i + 1) spi_byte(fr[i], rx_tmp); spi_close; spi_cmd(CLOSE);
            tx_en = 1; drain; spi_read(GET_DIV, v); spi_read(FLAGS, w);
            if (bad != 0 || sym != exp_n || v != 2 || w != 0) n = n + 1;
            spi_read(SEUS, v); if (v != 0) n = n + 1;
        end
        check(n == 0, "A command with one wrong bit: 136 cases, none does anything");

        reset_all; spi_cmd(CLOSE); spi_open; spi_byte(CONT, rx_tmp); spi_byte(8'h77, rx_tmp); spi_close; spi_read(FLAGS, v); spi_read(STATUS, w);
        check(v == 8'h81 && w[4:0] == 0, "Bytes after a reset, with no frame open: dropped, with a warning");
        reset_all; text9; ref_frame(9); spi_frame(9); spi_cmd(CLOSE); spi_cmd(CLOSE); spi_read(FLAGS, v); n = (v != 0);
        spi_open; spi_byte(CONT, rx_tmp); spi_byte(8'h77, rx_tmp); spi_byte(8'h78, rx_tmp); spi_close; spi_cmd(CLOSE);
        spi_read(CRC_HI, v); spi_read(CRC_LO, w); if ({v, w} != 16'h29B1) n = n + 1;
        tx_en = 1; drain; spi_read(FLAGS, v);
        check(n == 0 && bad == 0 && sym == exp_n && v == 8'h82, "A closed frame takes no more bytes and no other CRC");

        // A sampler that stays quiet does no harm, but it has to be noticed: as soon as a pin moves
        n = 0;
        for (k5 = 3; k5 < 6; k5 = k5 + 1) for (j = 0; j < 2; j = j + 1) begin
            reset_all; @(negedge clk); #1 bad_ck = j; take_clock(k5); repeat (300) @(posedge clk); #1;
            if (dut.u_lane_a.seu_count != 0) n = n + 1;                         // nothing moved: nothing to say
            text9; ref_frame(9); spi_frame(9); spi_cmd(CLOSE); tx_en = 1; drain;
            if (dut.u_lane_a.seu_count == 0 || bad != 0 || sym != exp_n) n = n + 1;
            @(negedge clk); #1 give_clock(k5); repeat (4) @(posedge clk); #1;
        end
        check(n == 0, "A sampler that stays quiet: noticed, and the frame goes out");

        // Pins at the shortest times of the datasheet, right at the clock edge, each one seen late or not by each sampler: no false alarm
        reset_all; skew = 1; spi_write(SET_DIV, 8'd4); tx_en = 1; n = 0;
        for (f = 0; f < 40; f = f + 1) begin
            for (i = 0; i < 12; i = i + 1) fr[i] = $random(seed);
            ref_frame(12); spi_cs_n = 0; spi_wait(3);
            for (i = -1; i < 12; i = i + 1) begin
                v = (i < 0) ? START : fr[i];
                for (j = 7; j >= 0; j = j - 1) begin                            // the bit changes 1 cycle before the edge, or 2 after the last one
                    if (f % 2) begin spi_mosi = v[j]; spi_wait(3); end else begin spi_wait(2); spi_mosi = v[j]; spi_wait(1); end
                    spi_sck = 1; spi_wait(f % 2 ? 2 : 3);
                    if (f % 2) begin spi_mosi = (j > 0) ? v[j-1] : (i < 11) ? fr[i+1][7] : 1'b0; spi_wait(1); end
                    spi_sck = 0;
                end
            end
            spi_wait(3); spi_cs_n = 1; spi_wait(3); spi_cmd(CLOSE); drain;
        end
        skew = 0; spi_read(SEUS, v); spi_read(FLAGS, w);
        check(v == 0 && w == 0 && bad == 0 && sym == exp_n, "The fastest SPI, with samplers that disagree: no false alarm");

        // The same times, with a host in step with this clock: after the last bit MOSI, SCK and CS change one after another, and one sampler sees all of it first
        n = 0; step = 1;
        for (first = 0; first < 3; first = first + 1) for (off = 3; off < 8; off = off + 1) begin
            reset_all; skew = 1;
            for (f = 0; f < 12; f = f + 1) begin
                spi_cs_n = 0; spi_wait(3); v = WHO;
                for (j = 7; j >= 0; j = j - 1) begin
                    spi_mosi = v[j]; spi_wait(1); spi_sck = 1; spi_wait(2); if (j == 0) spi_mosi = 0;
                    spi_wait(1); if (j == 0 && off == 3) spi_cs_n = 1; spi_sck = 0; spi_wait(j ? 2 : off - 3);
                end
                spi_cs_n = 1; spi_wait(8);
            end
            skew = 0; if (dut.u_lane_a.seu_count != 0) n = n + 1;
        end
        step = 0; check(n == 0, "A host in step with the chip: no hits that never happened");

        // A wrong bit in the memory, and a new word that comes in while the scrubber is on it, at each of its 64 phases: it is repaired and counted, once
        n = 0; total = 0;
        for (off = -1; off < 64; off = off + 1) begin       // the first time, only to see how many cycles that word takes
            reset_all; spi_half = 3; for (i = 0; i < 15; i = i + 1) fr[i] = $random(seed);
            ref_frame(15); spi_frame(14); @(negedge clk);
            while ({dut.u_lane_a.u_fifo.scrub_ptr, dut.u_lane_a.u_fifo.phase} != (off < 0 ? 0 : off)) @(negedge clk);
            fork
                begin spi_open; spi_byte(CONT, rx_tmp); spi_byte(fr[14], rx_tmp); spi_close; end
                if (off < 0) while (!dut.u_lane_a.wr_en) begin @(negedge clk); total = total + 1; end
                else begin
                    repeat (total - 20) @(negedge clk); k5 = ((total + off) % 64) / 4;      // the place that the scrubber will be on
                    dut.u_mem.gen_col[6].u_col.mem[k5] = ~dut.u_mem.gen_col[6].u_col.mem[k5];
                end
            join
            spi_half = 5; repeat (140) @(posedge clk); spi_read(SCRUBS, v); spi_read(SEUS, w);
            spi_cmd(CLOSE); tx_en = 1; drain; if (off >= 0 && k5 > 0 && k5 < 14 && (v != 1 || w != 1 || bad != 0 || sym != exp_n)) n = n + 1;
        end
        check(n == 0, "A repair that a new word cancels: done later, and counted once");

        reset_all; for (i = 0; i < 40; i = i + 1) fr[i] = i; spi_frame(40); spi_read(FLAGS, v);
        check(v == 8'h8F, "24 lost bytes: the count stays at 15");

        // The memory is full and the first byte of a new frame does not fit. The frame keeps its sync word, and the CRC, which counts that byte, gives it away
        reset_all; spi_write(SET_DIV, 8'd5); for (i = 0; i < 14; i = i + 1) fr[i] = $random(seed); ref_frame(14); spi_frame(14); spi_cmd(CLOSE);
        for (i = 0; i < 3; i = i + 1) fr[i] = 8'hE1 + i; spi_frame(1); spi_read(FLAGS, w); tx_en = 1; while (dut.u_lane_a.count > 10) @(posedge clk);
        #1 spi_open; spi_byte(CONT, rx_tmp); spi_byte(fr[1], rx_tmp); spi_byte(fr[2], rx_tmp); spi_close; spi_cmd(CLOSE);
        {fr[2], fr[3]} = ref_crc(3); fr[0] = 8'hE2; fr[1] = 8'hE3; ref_bytes(4); drain; spi_read(FRAMES, v);
        check(w == 8'h81 && v == 8'h02 && bad == 0 && sym == exp_n, "A frame whose first byte does not fit still starts");

        reset_all; for (i = 0; i < 15; i = i + 1) fr[i] = $random(seed); ref_frame(15); spi_frame(15); spi_cmd(CLOSE); spi_read(FLAGS, v); spi_read(STATUS, w);
        spi_write(SET_DIV, 8'd3); tx_en = 1; drain; spi_read(FLAGS, rx_tmp);
        check(v == 8'h10 && w == 8'h90 && rx_tmp == 8'h00 && bad == 0 && sym == exp_n, "Only the low byte of the CRC waits for room: the flag says it");

        reset_all; for (i = 0; i < 9; i = i + 1) fr[i] = $random(seed); ref_frame(9); spi_frame(1); spi_cmd(BIST_ECC);
        spi_open; spi_byte(CONT, rx_tmp); for (i = 1; i < 9; i = i + 1) spi_byte(fr[i], rx_tmp); spi_close; repeat (140) @(posedge clk); spi_read(SEUS, v); spi_read(SCRUBS, w);
        spi_cmd(CLOSE); tx_en = 1; drain; check(v == 0 && w == 0 && bad == 0 && sym == exp_n, "BIST ECC with a single byte: nothing, now or later");

        // A wrong word is counted as soon as it is next to go out, not when it goes. Here it is the third one, which waits for the 32 bits of the sync word: 8192 cycles
        n = 0;
        for (j = 1; j < 3; j = j + 1) begin
            reset_all; spi_write(SET_DIV, 8'd255); text9; spi_frame(3); tx_en = 1; repeat (2) @(posedge clk); #1;
            for (i = 0; i < j; i = i + 1) if (i) dut.u_mem.gen_col[3].u_col.mem[2] = ~dut.u_mem.gen_col[3].u_col.mem[2]; else dut.u_mem.gen_col[8].u_col.mem[2] = ~dut.u_mem.gen_col[8].u_col.mem[2];
            repeat (20) @(posedge clk); spi_read(j == 1 ? SEUS : MBUS, v); spi_read(SCRUBS, w);
            if (v != 1 || w != 0 || sym > 8) n = n + 1;
        end
        check(n == 0, "A wrong word at the exit is counted before it goes out");

        // BIST de ECC sin datos: no hace nada ni queda pendiente
        reset_all; spi_cmd(BIST_ECC); repeat (40) @(posedge clk); text9; spi_frame(9); ref_frame(9); spi_cmd(CLOSE); tx_en = 1; drain;
        spi_read(SEUS, v); spi_read(SCRUBS, w);           check(v == 0 && w == 0 && bad == 0, "BIST ECC con la FIFO vacia: sin efecto");
    end endtask
endmodule
`default_nettype wire
